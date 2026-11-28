import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/widgets/responsive_content.dart';
import '../data/cash_request_repository.dart';
import '../models/cash_request.dart';

class CashRequestFormPage extends StatefulWidget {
  const CashRequestFormPage({
    super.key,
    required this.repository,
    this.request,
  });

  final CashRequestRepository repository;
  final CashRequest? request;

  @override
  State<CashRequestFormPage> createState() => _CashRequestFormPageState();
}

class _CashRequestFormPageState extends State<CashRequestFormPage> {
  static const ink = Color(0xFF111111);
  static const categories = [
    'Office supplies',
    'Travel & transport',
    'Meals & refreshments',
    'Maintenance',
    'Utilities',
    'Other',
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  late final TextEditingController _purposeController;
  String? _category;
  DateTime? _neededBy;
  PickedRequestFile? _pickedFile;
  bool _saving = false;
  String? _workingRequestId;

  bool get _isEditing => widget.request != null;

  @override
  void initState() {
    super.initState();
    final request = widget.request;
    _amountController = TextEditingController(
      text: request == null ? '' : _amountText(request.amountMinor),
    );
    _purposeController = TextEditingController(text: request?.purpose ?? '');
    _category = request?.category;
    _workingRequestId = request?.id;
    _neededBy = request?.neededBy;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _purposeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final categoryOptions = [...categories];
    if (_category != null && !categoryOptions.contains(_category)) {
      categoryOptions.add(_category!);
    }
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F7F7),
        foregroundColor: ink,
        elevation: 0,
        title: Text(
          _isEditing ? 'Edit request' : 'New cash request',
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
      ),
      body: ResponsiveContent(
        maxWidth: 900,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
            children: [
              _IntroCard(editing: _isEditing),
              const SizedBox(height: 22),
              const _FieldLabel('Amount requested'),
              const SizedBox(height: 8),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                decoration: _decoration(
                  hint: '0.00',
                  prefix: const Padding(
                    padding: EdgeInsets.only(left: 14, right: 10),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        'SAR',
                        style: TextStyle(
                          color: ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                validator: _validateAmount,
              ),
              const SizedBox(height: 19),
              const _FieldLabel('Purpose'),
              const SizedBox(height: 8),
              TextFormField(
                controller: _purposeController,
                minLines: 3,
                maxLines: 5,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: _decoration(
                  hint: 'Explain why you need the cash...',
                ),
                validator: (value) {
                  final text = value?.trim() ?? '';
                  if (text.isEmpty) return 'Please enter the request purpose.';
                  if (text.length > 500) return 'Maximum 500 characters.';
                  return null;
                },
              ),
              const SizedBox(height: 6),
              const _FieldLabel('Category'),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: _decoration(hint: 'Select a category'),
                items: categoryOptions
                    .map(
                      (value) =>
                          DropdownMenuItem(value: value, child: Text(value)),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _category = value),
              ),
              const SizedBox(height: 19),
              const _FieldLabel('Required by'),
              const SizedBox(height: 8),
              InkWell(
                onTap: _selectDate,
                borderRadius: BorderRadius.circular(14),
                child: InputDecorator(
                  decoration: _decoration(
                    hint: 'Select date',
                    suffix: const Icon(Icons.calendar_month_outlined),
                  ),
                  child: Text(
                    _neededBy == null ? 'Select date' : _formatDate(_neededBy!),
                    style: TextStyle(
                      color: _neededBy == null ? const Color(0xFF999999) : ink,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 21),
              const _FieldLabel('Supporting document'),
              const SizedBox(height: 8),
              _AttachmentPicker(
                file: _pickedFile,
                onPick: _pickFile,
                onRemove: () => setState(() => _pickedFile = null),
              ),
              const SizedBox(height: 8),
              const Text(
                'PDF, JPG, PNG or WEBP · Maximum 10 MB',
                style: TextStyle(color: Color(0xFF999999), fontSize: 11),
              ),
              const SizedBox(height: 26),
              SizedBox(
                height: 54,
                child: FilledButton(
                  onPressed: _saving ? null : () => _save(submit: true),
                  style: FilledButton.styleFrom(
                    backgroundColor: ink,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Submit request',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 52,
                child: OutlinedButton(
                  onPressed: _saving ? null : () => _save(submit: false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ink,
                    side: const BorderSide(color: Color(0xFFDADADA)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                  ),
                  child: const Text(
                    'Save as draft',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  InputDecoration _decoration({String? hint, Widget? prefix, Widget? suffix}) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: prefix,
      suffixIcon: suffix,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE6E6E6)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFE6E6E6)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ink, width: 1.3),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFB42318)),
      ),
    );
  }

  String? _validateAmount(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) return 'Please enter an amount.';
    if (!RegExp(r'^\d{1,12}(\.\d{1,2})?$').hasMatch(raw)) {
      return 'Enter a valid amount with up to 2 decimal places.';
    }
    final minor = _parseMinor(raw);
    if (minor == null || minor <= 0) return 'Amount must be greater than zero.';
    return null;
  }

  int? _parseMinor(String value) {
    final parts = value.trim().split('.');
    final whole = int.tryParse(parts[0]);
    if (whole == null) return null;
    final fraction = parts.length == 1 ? '00' : parts[1].padRight(2, '0');
    final cents = int.tryParse(fraction);
    if (cents == null) return null;
    return whole * 100 + cents;
  }

  String _amountText(int minor) =>
      '${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

  Future<void> _selectDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _neededBy ?? today,
      firstDate: DateTime(today.year, today.month, today.day),
      lastDate: DateTime(today.year + 5),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: ink,
            onPrimary: Colors.white,
            onSurface: ink,
          ),
        ),
        child: child!,
      ),
    );
    if (selected != null) setState(() => _neededBy = selected);
  }

  Future<void> _pickFile() async {
    try {
      // file_picker v12+ exposes a static single-file picker and returns
      // PlatformFile? directly (not FilePickerResult).
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      final fileSize = await file.length() ?? bytes.length;

      if (fileSize < 1 || fileSize > CashRequestRepository.maxFileBytes) {
        _showMessage('Please select a file smaller than 10 MB.');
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
        _showMessage('This file type is not supported.');
        return;
      }

      setState(() {
        _pickedFile = PickedRequestFile(
          name: file.name,
          extension: extension == 'jpeg' ? 'jpg' : extension,
          mimeType: mime,
          sizeBytes: fileSize,
          bytes: bytes,
        );
      });
    } catch (error) {
      _showMessage('Unable to select file: $error');
    }
  }

  Future<void> _save({required bool submit}) async {
    if (!_formKey.currentState!.validate()) return;
    final amountMinor = _parseMinor(_amountController.text);
    if (amountMinor == null || amountMinor <= 0) return;

    setState(() => _saving = true);
    try {
      String? requestId = _workingRequestId ?? widget.request?.id;

      // Save as draft first when a new attachment is selected. The attachment
      // row needs a real request ID, and the request is not submitted until
      // its supporting document has been stored successfully.
      if (_pickedFile != null) {
        requestId = await widget.repository.saveRequest(
          purpose: _purposeController.text,
          amountMinor: amountMinor,
          category: _category,
          neededBy: _neededBy,
          submit: false,
          requestId: requestId,
        );
        _workingRequestId = requestId;

        await widget.repository.uploadRequestAttachment(
          requestId: requestId,
          file: _pickedFile!,
        );
      }

      if (submit) {
        requestId = await widget.repository.saveRequest(
          purpose: _purposeController.text,
          amountMinor: amountMinor,
          category: _category,
          neededBy: _neededBy,
          submit: true,
          requestId: requestId,
        );
        _workingRequestId = requestId;
      } else if (requestId == null) {
        requestId = await widget.repository.saveRequest(
          purpose: _purposeController.text,
          amountMinor: amountMinor,
          category: _category,
          neededBy: _neededBy,
          submit: false,
        );
        _workingRequestId = requestId;
      } else if (_pickedFile == null) {
        requestId = await widget.repository.saveRequest(
          purpose: _purposeController.text,
          amountMinor: amountMinor,
          category: _category,
          neededBy: _neededBy,
          submit: false,
          requestId: requestId,
        );
      }

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(submit ? 'Request submitted.' : 'Draft saved.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _showMessage(_friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  String _friendlyError(Object error) {
    final value = error.toString().replaceFirst('Exception: ', '');
    if (value.contains('No eligible level-one approver')) {
      return 'Your organization has not configured an eligible approver for this request. Please contact your administrator.';
    }
    if (value.contains('Administrators cannot create')) {
      return 'Administrator accounts cannot submit employee cash requests.';
    }
    return value;
  }

  static String _formatDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.editing});
  final bool editing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: const Color(0xFF111111),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.account_balance_wallet_outlined,
            color: Colors.white,
            size: 27,
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editing ? 'Update your request' : 'Request petty cash',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Enter the details below. All amounts are in Saudi Riyal.',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    height: 1.4,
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

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: const TextStyle(
      color: Color(0xFF222222),
      fontSize: 13,
      fontWeight: FontWeight.w800,
    ),
  );
}

class _AttachmentPicker extends StatelessWidget {
  const _AttachmentPicker({
    required this.file,
    required this.onPick,
    required this.onRemove,
  });

  final PickedRequestFile? file;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: file == null ? onPick : null,
      borderRadius: BorderRadius.circular(15),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: const Color(0xFFE6E6E6)),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F1F1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                file == null
                    ? Icons.cloud_upload_outlined
                    : Icons.insert_drive_file_outlined,
                color: const Color(0xFF222222),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file?.name ?? 'Attach a file',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF222222),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    file == null
                        ? 'Upload a receipt or supporting document'
                        : '${(file!.sizeBytes / 1024).ceil()} KB selected',
                    style: const TextStyle(
                      color: Color(0xFF888888),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            if (file == null)
              const Icon(Icons.add_circle_outline, color: Color(0xFF555555))
            else
              IconButton(
                onPressed: onRemove,
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Remove attachment',
              ),
          ],
        ),
      ),
    );
  }
}
