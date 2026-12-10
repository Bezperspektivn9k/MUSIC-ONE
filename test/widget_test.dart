import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_one/main.dart';

void main() {
  testWidgets('MUSIC ONE starts successfully', (WidgetTester tester) async {
    await tester.pumpWidget(const MusicOneApp());

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.text('MUSIC ONE'), findsWidgets);
  });
}
