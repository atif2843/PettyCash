import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pettycash/features/requests/models/cash_request.dart';
import 'package:pettycash/features/requests/widgets/request_card.dart';

void main() {
  testWidgets('request card emphasizes requester name and retains number', (
    tester,
  ) async {
    final request = CashRequest(
      id: 'request-id',
      organizationId: 'organization-id',
      requestNumber: 'REQ-001',
      requesterId: 'employee-id',
      requesterName: 'Alex Employee',
      purpose: 'Office supplies',
      category: null,
      amountMinor: 12500,
      currencyCode: 'SAR',
      neededBy: null,
      status: 'submitted',
      currentApprovalLevel: 1,
      submittedAt: DateTime(2026, 11, 7),
      createdAt: DateTime(2026, 11, 7),
      updatedAt: DateTime(2026, 11, 7),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RequestCard(request: request, onTap: () {}),
        ),
      ),
    );

    final requesterName = tester.widget<Text>(find.text('Alex Employee'));
    final requestNumber = tester.widget<Text>(find.text('REQ-001'));
    expect(requesterName.style?.fontSize, 16);
    expect(requestNumber.style?.fontSize, 11);
  });
}
