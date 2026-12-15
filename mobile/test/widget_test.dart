import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_pc_mobile/main.dart';

void main() {
  testWidgets('HomePcApp renders navigation destinations', (WidgetTester tester) async {
    await tester.pumpWidget(const HomePcApp());
    await tester.pump();

    expect(find.text('Home PC Remote'), findsOneWidget);
    expect(find.text('Remote'), findsOneWidget);
    expect(find.text('แชร์จอ'), findsOneWidget);
    expect(find.text('Antigravity'), findsOneWidget);
    expect(find.text('PC'), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsOneWidget);
  });
}
