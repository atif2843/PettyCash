import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/responsive_content.dart';
import '../data/expense_repository.dart';

class ExpenseFormPage extends StatefulWidget {
  const ExpenseFormPage({
    super.key,
    required this.repository,
    required this.currencyCode,
    this.report,
  });

  final ExpenseRepository repository;
  final String currencyCode;
  final Map<String, dynamic>? report;

  @override
  State<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends State<ExpenseFormPage> {
  static const ink = Color(0xFF111111);
  static const muted = Color(0xFF888888);
  final _formKey = GlobalKey<FormState>();
  final List<_ExpenseDraft> _lines = [];
  List<Map<String, dynamic>> _allocations = [];
  String? _allocationId;
  String? _loadError;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final report = widget.report;
      _allocations = await widget.repository.fetchAvailableAllocations(
        editingAllocationId: report?['allocation_id']?.toString(),
        editingReportTotalMinor: _toInt(report?['total_minor']),
      );
      if (report != null) {
        _allocationId = report['allocation_id']?.toString();
        for (final raw in (report['lines'] as List? ?? const [])) {
          final line = Map<String, dynamic>.from(raw as Map);
          _lines.add(_ExpenseDraft.fromMap(line));
        }
      }
      if (_allocationId == null && _allocations.isNotEmpty) {
        _allocationId = _allocations.first['id'].toString();
      }
      if (_lines.isEmpty) _lines.add(_ExpenseDraft());
    } catch (_) {
      _loadError =
          'Unable to load available cash. Check your connection and try again.';
      await _showErrorDialog(_loadError!, title: 'Unable to load allocations');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _toInt(dynamic value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;

  int? get _selectedAllocationRemainingMinor {
    final allocationId = _allocationId;
    if (allocationId == null) return null;
    for (final allocation in _allocations) {
      if (allocation['id'].toString() == allocationId) {
        return _toInt(allocation['remaining_minor']);
      }
    }
    return null;
  }

  int _parseMinor(String value) {
    final normalized = value.trim().replaceAll(',', '');
    final parsed = double.tryParse(normalized);
    if (parsed == null || !parsed.isFinite || parsed <= 0) return 0;
    return (parsed * 100).round();
  }

  int? _parseOptionalMinor(String value) {
    final normalized = value.trim().replaceAll(',', '');
    if (normalized.isEmpty) return 0;
    final parsed = double.tryParse(normalized);
    if (parsed == null || !parsed.isFinite || parsed < 0) return null;
    return (parsed * 100).round();
  }

  String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _money(int minor) =>
      '${widget.currencyCode} ${(minor ~/ 100).toString()}.${(minor % 100).toString().padLeft(2, '0')}';

  Future<void> _pickDate(_ExpenseDraft line) async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: line.date,
      firstDate: DateTime(today.year - 5),
      lastDate: DateTime(today.year + 1),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: ink,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (selected != null && mounted) setState(() => line.date = selected);
  }

  Future<void> _pickReceipt(_ExpenseDraft line) async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null) return;
      final bytes = Uint8List.fromList(await file.readAsBytes());
      if (bytes.isEmpty || bytes.length > ExpenseRepository.maxFileBytes) {
        await _showErrorDialog('Please select a receipt smaller than 10 MB.');
        return;
      }
      final extension = (file.extension ?? '').toLowerCase();
      final mime = switch (extension) {
        'pdf' => 'application/pdf',
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => '',
      };
      if (mime.isEmpty) {
        await _showErrorDialog('This file type is not supported.');
        return;
      }
      if (!mounted) return;
      setState(() {
        line.receiptName = file.name;
        line.receiptExtension = extension == 'jpeg' ? 'jpg' : extension;
        line.receiptMime = mime;
        line.receiptBytes = bytes;
      });
    } catch (_) {
      await _showErrorDialog(
        'We could not access that receipt. Try selecting it again.',
        title: 'Unable to select receipt',
      );
    }
  }

  Future<void> _save({required bool submit}) async {
    if (!_formKey.currentState!.validate()) return;
    if (_allocationId == null) {
      await _showErrorDialog(
        'You need a disbursed cash allocation with money remaining before recording expenses.',
        title: 'No cash available',
      );
      return;
    }
    final lines = <Map<String, dynamic>>[];
    for (final line in _lines) {
      final amount = _parseMinor(line.amount.text);
      final parentCompany = line.parentCompany;
      final vatAmount = line.category == 'VAT Utilities'
          ? _parseOptionalMinor(line.vatAmount.text)
          : 0;
      if (amount <= 0) {
        await _showErrorDialog('Enter a valid amount for every expense.');
        return;
      }
      if (parentCompany == null || vatAmount == null || vatAmount > amount) {
        await _showErrorDialog(
          'Choose a parent company and enter a valid VAT amount no greater than the expense amount.',
        );
        return;
      }
      lines.add({
        'category': line.category,
        'parent_company': parentCompany,
        'description': line.description.text.trim(),
        'amount_minor': amount,
        'vat_amount_minor': vatAmount,
        'expense_date': _dateOnly(line.date),
        'merchant': line.merchant.text.trim(),
      });
    }

    setState(() => _saving = true);
    try {
      late final List<Map<String, dynamic>> allocations;
      try {
        allocations = await widget.repository.fetchAvailableAllocations(
          editingAllocationId: widget.report?['allocation_id']?.toString(),
          editingReportTotalMinor: _toInt(widget.report?['total_minor']),
        );
      } catch (_) {
        await _showErrorDialog(
          'We could not verify the latest cash balance. Check your connection and try again.',
          title: 'Unable to verify available cash',
        );
        return;
      }

      Map<String, dynamic>? selectedAllocation;
      for (final allocation in allocations) {
        if (allocation['id'].toString() == _allocationId) {
          selectedAllocation = allocation;
          break;
        }
      }
      if (selectedAllocation == null) {
        await _showErrorDialog(
          'This cash allocation is no longer active or has no available balance. Refresh the form and choose another allocation.',
          title: 'Cash allocation unavailable',
        );
        return;
      }
      final remaining = _toInt(selectedAllocation['remaining_minor']);
      final total = lines.fold<int>(
        0,
        (sum, line) => sum + _toInt(line['amount_minor']),
      );
      if (total > remaining) {
        await _showErrorDialog(
          'Your expense total is ${_money(total)}, but only ${_money(remaining)} remains available for this allocation. Reduce the amount and try again.',
          title: 'Expense total exceeds available cash',
        );
        return;
      }

      late final String reportId;
      try {
        reportId = await widget.repository.saveReport(
          allocationId: _allocationId!,
          reportId: widget.report?['id']?.toString(),
          lines: lines,
          submit: submit,
        );
      } catch (error) {
        await _showErrorDialog(
          _saveErrorMessage(error),
          title: 'Unable to save expense report',
        );
        return;
      }

      late final List<Map<String, dynamic>> savedLines;
      try {
        final saved = await widget.repository.fetchReport(reportId);
        savedLines = (saved['lines'] as List).cast<Map<String, dynamic>>();
      } catch (_) {
        await _showErrorDialog(
          'Your expense report was saved, but we could not reload its saved lines. The report is safe; reopen it to verify before trying again.',
          title: 'Report saved, but could not reload',
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }

      try {
        for (var i = 0; i < _lines.length; i++) {
          final draft = _lines[i];
          if (draft.receiptBytes == null) continue;
          await widget.repository.uploadReceipt(
            expenseLineId: savedLines[i]['id'].toString(),
            name: draft.receiptName!,
            extension: draft.receiptExtension!,
            mimeType: draft.receiptMime!,
            bytes: draft.receiptBytes!,
          );
        }
      } catch (_) {
        await _showErrorDialog(
          'Your expense report was saved, but one or more receipts could not be uploaded. The report is safe; reopen it to verify the receipt attachments.',
          title: 'Report saved with a receipt issue',
        );
        if (mounted) Navigator.pop(context, true);
        return;
      }

      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(submit ? 'Expense report submitted.' : 'Draft saved.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _saveErrorMessage(Object error) {
    final details = error.toString().toLowerCase();
    if (details.contains('parent company')) {
      return 'Select NVSS or Turbo for every expense item, then try again.';
    }
    if (details.contains('vat amount')) {
      return 'Enter a valid VAT amount that does not exceed the expense amount.';
    }
    if (details.contains('expense category')) {
      return 'Choose Utilities or VAT Utilities for each new expense item.';
    }
    if (details.contains('reported expenses exceed')) {
      return 'Your expense total exceeds the cash available for this allocation. Reduce the total and try again.';
    }
    if (details.contains('reported expenses and returns exceed')) {
      return 'Other expense reports or cash returns have used the remaining allocation balance. Reduce the total and try again.';
    }
    if (details.contains('cash must be disbursed before expenses')) {
      return 'No cash has been disbursed for this allocation yet.';
    }
    if (details.contains('only active cash allocations')) {
      return 'This cash allocation is no longer active. Choose an active allocation and try again.';
    }
    if (details.contains('only your draft or returned expense report')) {
      return 'This expense report can no longer be edited because its status has changed. Refresh your reports and try again.';
    }
    return 'We could not save this expense report. Check your connection and try again. If the problem continues, contact your administrator.';
  }

  Future<void> _showErrorDialog(
    String message, {
    String title = 'Please check your information',
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.error_outline, color: Color(0xFFB42318)),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = _lines.fold<int>(
      0,
      (sum, line) => sum + _parseMinor(line.amount.text),
    );
    final remaining = _selectedAllocationRemainingMinor;
    final exceedsRemaining = remaining != null && total > remaining;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: Text(
          widget.report == null ? 'Add expenses' : 'Edit expenses',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 980,
        child: _loading
            ? const Center(child: CircularProgressIndicator(color: ink))
            : _loadError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.cloud_off_outlined,
                        size: 44,
                        color: muted,
                      ),
                      const SizedBox(height: 12),
                      Text(_loadError!, textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: _initialize,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            : _allocations.isEmpty
            ? const _NoAllocationState()
            : Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  children: [
                    _Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Cash allocation',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            initialValue: _allocationId,
                            isExpanded: true,
                            decoration: _decoration('Select allocation'),
                            items: _allocations.map((allocation) {
                              final amount = _toInt(
                                allocation['remaining_minor'],
                              );
                              final name = (allocation['allocation_name'] ?? '')
                                  .toString()
                                  .trim();
                              return DropdownMenuItem(
                                value: allocation['id'].toString(),
                                child: Text(
                                  '${name.isEmpty ? 'Cash allocation' : name} | Remaining ${_money(amount)}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                            onChanged: widget.report == null
                                ? (value) =>
                                      setState(() => _allocationId = value)
                                : null,
                          ),
                          const SizedBox(height: 7),
                          const Text(
                            'Expenses must belong to cash already received by you.',
                            style: TextStyle(color: muted, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Expense items',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _lines.add(_ExpenseDraft())),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add item'),
                          style: TextButton.styleFrom(foregroundColor: ink),
                        ),
                      ],
                    ),
                    ...List.generate(
                      _lines.length,
                      (index) => _buildLineCard(index),
                    ),
                    const SizedBox(height: 14),
                    _Panel(
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Total expenses',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                          Text(
                            _money(total),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (remaining != null && total > remaining) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1F0),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFF3B5B2)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.error_outline,
                              color: Color(0xFFB42318),
                              size: 19,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                'Your expense total is ${_money(total)}, but only ${_money(remaining)} remains. Reduce the total before saving or submitting.',
                                style: const TextStyle(
                                  color: Color(0xFF8F1D18),
                                  fontSize: 12,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    OutlinedButton(
                      onPressed: _saving || exceedsRemaining
                          ? null
                          : () => _save(submit: false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ink,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        side: const BorderSide(color: Color(0xFFDDDDDD)),
                      ),
                      child: const Text(
                        'Save as draft',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: _saving || exceedsRemaining
                          ? null
                          : () => _save(submit: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: ink,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: _saving
                          ? const SizedBox(
                              height: 19,
                              width: 19,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              'Submit expense report',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildLineCard(int index) {
    final line = _lines[index];
    final categories = ['Utilities', 'VAT Utilities'];
    if (!categories.contains(line.category)) {
      categories.add(line.category);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Expense ${index + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                if (_lines.length > 1)
                  IconButton(
                    onPressed: () => setState(() {
                      _lines.removeAt(index).dispose();
                    }),
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Color(0xFFB42318),
                    ),
                    tooltip: 'Remove item',
                  ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: line.parentCompany,
              decoration: _decoration('Parent company'),
              items: const ['NVSS', 'Turbo']
                  .map(
                    (value) =>
                        DropdownMenuItem(value: value, child: Text(value)),
                  )
                  .toList(),
              validator: (value) =>
                  value == null ? 'Select a parent company' : null,
              onChanged: (value) => setState(() => line.parentCompany = value),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: line.category,
              decoration: _decoration('Category'),
              items: categories
                  .map(
                    (value) =>
                        DropdownMenuItem(value: value, child: Text(value)),
                  )
                  .toList(),
              onChanged: (value) =>
                  setState(() => line.category = value ?? 'Utilities'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: line.description,
              decoration: _decoration('Description'),
              validator: (v) => (v == null || v.trim().isEmpty)
                  ? 'Enter a description'
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: line.merchant,
              decoration: _decoration('Merchant / Store (optional)'),
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: line.amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: _decoration('Amount (${widget.currencyCode})'),
              validator: (value) =>
                  _parseMinor(value ?? '') <= 0 ? 'Enter a valid amount' : null,
              onChanged: (_) => setState(() {}),
            ),
            if (line.category == 'VAT Utilities') ...[
              const SizedBox(height: 10),
              TextFormField(
                controller: line.vatAmount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration:
                    _decoration(
                      'VAT amount (${widget.currencyCode}) (optional)',
                    ).copyWith(
                      helperText:
                          'Included in the expense amount; it will not be added again.',
                    ),
                validator: (value) {
                  final vatAmount = _parseOptionalMinor(value ?? '');
                  if (vatAmount == null) return 'Enter a valid VAT amount';
                  if (vatAmount > _parseMinor(line.amount.text)) {
                    return 'VAT cannot exceed the expense amount';
                  }
                  return null;
                },
              ),
            ],
            const SizedBox(height: 10),
            InkWell(
              onTap: () => _pickDate(line),
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                decoration: _decoration('Expense date'),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 17),
                    const SizedBox(width: 9),
                    Text(
                      '${line.date.day.toString().padLeft(2, '0')}/${line.date.month.toString().padLeft(2, '0')}/${line.date.year}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _pickReceipt(line),
              icon: const Icon(Icons.attach_file, size: 18),
              label: Text(
                line.receiptName ?? 'Attach receipt (optional)',
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: ink,
                alignment: Alignment.centerLeft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _decoration(String label) => InputDecoration(
    labelText: label,
    filled: true,
    fillColor: const Color(0xFFFAFAFA),
    contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE8E8E8)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE8E8E8)),
    ),
  );
}

class _ExpenseDraft {
  _ExpenseDraft({this.category = 'Utilities'})
    : date = DateTime.now(),
      description = TextEditingController(),
      merchant = TextEditingController(),
      amount = TextEditingController(),
      vatAmount = TextEditingController();

  factory _ExpenseDraft.fromMap(Map<String, dynamic> map) {
    final draft = _ExpenseDraft(
      category: (map['category'] ?? 'Utilities').toString(),
    );
    draft.parentCompany = map['parent_company']?.toString();
    draft.description.text = (map['description'] ?? '').toString();
    draft.merchant.text = (map['merchant'] ?? '').toString();
    final minor = (map['amount_minor'] as num?)?.toInt() ?? 0;
    draft.amount.text =
        '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
    final vatMinor = (map['vat_amount_minor'] as num?)?.toInt() ?? 0;
    draft.vatAmount.text =
        '${vatMinor ~/ 100}.${(vatMinor % 100).toString().padLeft(2, '0')}';
    draft.date =
        DateTime.tryParse((map['expense_date'] ?? '').toString()) ??
        DateTime.now();
    return draft;
  }

  String category;
  String? parentCompany;
  DateTime date;
  final TextEditingController description;
  final TextEditingController merchant;
  final TextEditingController amount;
  final TextEditingController vatAmount;
  String? receiptName;
  String? receiptExtension;
  String? receiptMime;
  Uint8List? receiptBytes;

  void dispose() {
    description.dispose();
    merchant.dispose();
    amount.dispose();
    vatAmount.dispose();
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(17),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFEAEAEA)),
    ),
    child: child,
  );
}

class _NoAllocationState extends StatelessWidget {
  const _NoAllocationState();
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.account_balance_wallet_outlined,
            size: 48,
            color: Color(0xFF999999),
          ),
          const SizedBox(height: 16),
          const Text(
            'No cash available',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
            'You can record expenses when you have disbursed cash remaining for use.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF888888), height: 1.45),
          ),
        ],
      ),
    ),
  );
}
