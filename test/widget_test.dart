import 'package:flutter_test/flutter_test.dart';

import 'package:twingl_onda/main.dart';

void main() {
  testWidgets('TwinglOnda shows initial prompt screen', (WidgetTester tester) async {
    await tester.pumpWidget(const TwinglOndaApp());

    expect(find.text('TwinglOnda'), findsOneWidget);
    expect(find.textContaining('What would you like'), findsOneWidget);
    expect(find.text('Start chain'), findsOneWidget);
  });
}
