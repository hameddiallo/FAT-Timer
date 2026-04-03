// import 'package:flutter/material.dart';
// import 'package:flutter_test/flutter_test.dart';

// import 'package:sprint_fat/main.dart';

// void main() {
//   testWidgets('SprintFAT app loads and shows main UI',
//       (WidgetTester tester) async {
//     // Build the app
//     await tester.pumpWidget(const SprintFATApp());

//     // Verify app title
//     expect(find.text('SprintFAT'), findsOneWidget);

//     // Verify initial status
//     expect(find.text('Ready'), findsOneWidget);

//     // Verify start button exists
//     expect(find.text('START SPRINT'), findsOneWidget);
//   });

//   testWidgets('Start button updates sprint status',
//       (WidgetTester tester) async {
//     await tester.pumpWidget(const SprintFATApp());

//     // Tap the START button
//     await tester.tap(find.text('START SPRINT'));
//     await tester.pump();

//     // Verify status changes to Running...
//     expect(find.text('Running...'), findsOneWidget);
//   });

//   testWidgets('Distance dropdown is present and selectable',
//       (WidgetTester tester) async {
//     await tester.pumpWidget(const SprintFATApp());

//     // Verify default distance
//     expect(find.text('60m'), findsOneWidget);

//     // Open dropdown
//     await tester.tap(find.byType(DropdownButton<String>));
//     await tester.pumpAndSettle();

//     // Select 100m
//     await tester.tap(find.text('100m').last);
//     await tester.pumpAndSettle();

//     // Verify new selection
//     expect(find.text('100m'), findsOneWidget);
//   });
// }
