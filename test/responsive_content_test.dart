import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pettycash/core/widgets/responsive_content.dart';

void main() {
  testWidgets('caps content width on a desktop viewport', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ResponsiveContent(
            child: SizedBox(
              key: ValueKey('content'),
              width: double.infinity,
              height: 80,
            ),
          ),
        ),
      ),
    );

    final contentRect = tester.getRect(find.byKey(const ValueKey('content')));
    expect(contentRect.width, 1200);
    expect(contentRect.center.dx, 800);
  });

  testWidgets('uses the available width on a mobile viewport', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ResponsiveContent(
            child: SizedBox(
              key: ValueKey('content'),
              width: double.infinity,
              height: 80,
            ),
          ),
        ),
      ),
    );

    expect(tester.getRect(find.byKey(const ValueKey('content'))).width, 390);
  });
}
