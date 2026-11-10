import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pettycash/core/widgets/refreshable_message.dart';

void main() {
  testWidgets('pulling a short empty state invokes its refresh callback', (
    tester,
  ) async {
    var refreshCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RefreshableMessage(
            onRefresh: () async {
              refreshCount++;
            },
            child: const Text('Nothing to show'),
          ),
        ),
      ),
    );

    await tester.dragFrom(const Offset(200, 80), const Offset(0, 350));
    await tester.pumpAndSettle();

    expect(refreshCount, 1);
  });
}
