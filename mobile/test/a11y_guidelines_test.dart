// Review 2026-12-12: Flutter's accessibility guideline checks as assertions
// for the primary journeys (the screen photographs only record them). Each
// screen is checked at 320 and 360 dp, in light and dark, at 100% and 200%
// text, in English and Serbian.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/app_state.dart';

import 'goldens/golden_harness.dart';

class _Journey {
  const _Journey(this.name, {required this.connected, this.open});

  final String name;
  final bool connected;
  final Future<void> Function(WidgetTester tester)? open;
}

final _journeys = <_Journey>[
  const _Journey('connect', connected: false),
  const _Journey('chats', connected: true),
  _Journey(
    'chat',
    connected: true,
    open: (tester) => tester.tap(find.text('@alice')),
  ),
  _Journey(
    'settings',
    connected: true,
    open: (tester) => tester.tap(find.byIcon(Icons.settings_outlined)),
  ),
];

void main() {
  for (final journey in _journeys) {
    for (final width in <double>[320, 360]) {
      for (final theme in <String, ThemeMode>{
        'light': ThemeMode.light,
        'dark': ThemeMode.dark,
      }.entries) {
        for (final scale in <double>[1, 2]) {
          for (final locale in <Locale>[
            const Locale('en'),
            const Locale('sr'),
          ]) {
            final name = '${journey.name} $width dp ${theme.key} '
                '${(scale * 100).round()}% ${locale.languageCode}';
            testWidgets('$name meets the guidelines', (tester) async {
              final semantics = tester.ensureSemantics();
              setWindowSize(tester, Size(width, 800));
              final AppState state = journey.connected
                  ? await connectedState()
                  : disconnectedState();
              await tester.pumpWidget(veritraTestApp(
                state: state,
                themeMode: theme.value,
                textScale: scale,
                locale: locale,
                disableAnimations: true,
              ));
              await tester.pumpAndSettle();
              if (journey.open != null) {
                await journey.open!(tester);
                await tester.pumpAndSettle();
              }
              expect(tester.takeException(), isNull);
              await expectLater(
                  tester, meetsGuideline(labeledTapTargetGuideline));
              await expectLater(
                  tester, meetsGuideline(androidTapTargetGuideline));
              // Named exception: the test font has no Cyrillic glyphs, so
              // Serbian text paints nothing and the contrast check samples
              // only background. English checks the same colours, and
              // navigation_bar_contrast_test.dart checks the theme's.
              if (locale.languageCode != 'sr') {
                await expectLater(
                    tester, meetsGuideline(textContrastGuideline));
              }
              semantics.dispose();
            });
          }
        }
      }
    }
  }
}
