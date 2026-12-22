import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realme_buds_t100/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('hides controls while disconnected', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const RealmeBudsT100App());
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('realme Buds T100'), findsOneWidget);
    expect(find.text('PC'), findsOneWidget);
    expect(find.text('Mobile'), findsOneWidget);
    expect(find.text('Earbuds Not Connected'), findsOneWidget);
    expect(find.text('Sound Effects'), findsNothing);
    expect(find.text('Volume Enhancer'), findsNothing);
    expect(find.text('Game Mode'), findsNothing);
    expect(find.text('Button Settings'), findsNothing);
  });
}
