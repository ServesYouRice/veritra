// Review 2026-12-12: the filled New chat action looked disabled. Inside an
// AppBar the icon took the bar's onSurface colour (1.40:1 light, 1.11:1 dark
// on the accent fill). The painted icon must clear 3:1 against its own fill,
// icon-only and with words, in both themes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/ui/theme.dart';
import 'package:private_messenger/ui/tokens.dart';
import 'package:private_messenger/ui/widgets/bar_action.dart';

Color _fill(WidgetTester tester) {
  final button = find.byWidgetPredicate(
    (w) => w is ButtonStyleButton || w is IconButton,
  );
  final material = tester.widget<Material>(
    find.descendant(of: button, matching: find.byType(Material)).first,
  );
  return material.color!;
}

Color _icon(WidgetTester tester) {
  final element = tester.element(find.byIcon(Icons.add_comment_outlined));
  final icon = element.widget as Icon;
  return icon.color ?? IconTheme.of(element).color!;
}

void main() {
  for (final entry in <String, ThemeData>{
    'light': veritraLightTheme(),
    'dark': veritraDarkTheme(),
  }.entries) {
    for (final width in <double>[360, 1000]) {
      testWidgets(
          '${entry.key} at $width dp: the filled action icon clears 3:1',
          (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: entry.value,
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Chats'),
              actions: <Widget>[
                BarAction(
                  label: 'New chat',
                  filled: true,
                  onPressed: () {},
                  icon: Icons.add_comment_outlined,
                ),
              ],
            ),
          ),
        ));
        final ratio = contrastRatio(_icon(tester), _fill(tester));
        expect(ratio, greaterThanOrEqualTo(3), reason: 'ratio $ratio');
      });
    }
  }
}
