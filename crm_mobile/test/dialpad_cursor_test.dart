import 'package:crm_mobile/injection/injection.dart';
import 'package:crm_mobile/widgets/in_app_dialpad_bottom_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Dialer cursor insertion and backspace logic', () {
    final controller = TextEditingController(text: '9090909090');

    // Simulate placing cursor at index 3: "909|0909090"
    controller.selection = const TextSelection.collapsed(offset: 3);

    // Insert '5' at cursor position
    final text = controller.text;
    final selection = controller.selection;
    int start = selection.start >= 0 ? selection.start : text.length;
    int end = selection.end >= 0 ? selection.end : text.length;

    final newText = text.replaceRange(start, end, '5');
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + 1),
    );

    expect(controller.text, equals('90950909090'));
    expect(controller.selection.baseOffset, equals(4));

    // Delete at cursor position
    final text2 = controller.text;
    final selection2 = controller.selection;
    int start2 = selection2.start >= 0 ? selection2.start : text2.length;

    final newText2 = text2.replaceRange(start2 - 1, start2, '');
    controller.value = TextEditingValue(
      text: newText2,
      selection: TextSelection.collapsed(offset: start2 - 1),
    );

    expect(controller.text, equals('9090909090'));
    expect(controller.selection.baseOffset, equals(3));
  });

  testWidgets('Dialer displays full 10-digit number without clipping on 393dp phone screen', (tester) async {
    await sl.reset();
    tester.view.physicalSize = const Size(393, 851);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: InAppDialpadBottomSheet(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Tap to paste'), findsOneWidget);

    for (final digit in ['9', '8', '4', '3', '4', '5', '9', '6', '7', '8']) {
      await tester.tap(find.text(digit).last);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Tap to paste'), findsNothing);
    expect(find.byTooltip('Copy phone number'), findsOneWidget);
    expect(find.byTooltip('Paste phone number'), findsOneWidget);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, '9843459678');

    final fieldSize = tester.getSize(find.byType(TextField));
    expect(fieldSize.width, greaterThanOrEqualTo(240));

    final scrollState = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(TextField),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollState.position.maxScrollExtent, 0.0);
  });
}
