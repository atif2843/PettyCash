import 'package:flutter/material.dart';

class RequestStatusBadge extends StatelessWidget {
  const RequestStatusBadge({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final normalized = status.toLowerCase();
    final (label, foreground, background) = switch (normalized) {
      'pending_approval' || 'submitted' => (
        'Pending',
        const Color(0xFF8A5A00),
        const Color(0xFFFFF4D8),
      ),
      'approved' => (
        'Approved',
        const Color(0xFF176B43),
        const Color(0xFFE6F5EC),
      ),
      'rejected' => (
        'Rejected',
        const Color(0xFFB42318),
        const Color(0xFFFFE9E7),
      ),
      'returned_for_correction' => (
        'Needs changes',
        const Color(0xFF6D4AA1),
        const Color(0xFFF1EAFE),
      ),
      'draft' => ('Draft', const Color(0xFF666666), const Color(0xFFF0F0F0)),
      'partially_disbursed' => (
        'Partially paid',
        const Color(0xFF245C91),
        const Color(0xFFE8F2FC),
      ),
      'disbursed' => (
        'Disbursed',
        const Color(0xFF176B43),
        const Color(0xFFE6F5EC),
      ),
      'cancelled' => (
        'Cancelled',
        const Color(0xFF666666),
        const Color(0xFFF0F0F0),
      ),
      'reconciliation_pending' => (
        'Reconciliation',
        const Color(0xFF245C91),
        const Color(0xFFE8F2FC),
      ),
      'closed' => ('Closed', const Color(0xFF176B43), const Color(0xFFE6F5EC)),
      _ => (
        normalized.replaceAll('_', ' '),
        const Color(0xFF666666),
        const Color(0xFFF0F0F0),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: foreground,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
