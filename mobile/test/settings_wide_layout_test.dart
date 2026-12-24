import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/features/settings/blocked_accounts_screen.dart';
import 'package:private_messenger/features/settings/settings_screen.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/ui/theme.dart';

import 'goldens/golden_harness.dart';

/// On a wide window a switch in Settings stays close to its label, so the eye
/// can follow the row. Phones use their full width.
void main() {
  /// Every switch row of the screen, with where its label starts and where
  /// its switch starts.
  Future<Map<String, ({double tile, double reach})>> switchRows(
    WidgetTester tester,
    Size window,
    String screen,
  ) async {
    // Tall enough to build every row at once; only the width matters here.
    setWindowSize(tester, Size(window.width, 4000));
    final state = await connectedState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen == 'settings'
            ? SettingsScreen(state: state)
            : BlockedAccountsScreen(state: state),
      ),
    );
    await tester.pumpAndSettle();
    final rows = <String, ({double tile, double reach})>{};
    for (final element in find.byType(SwitchListTile).evaluate()) {
      final row = find.byElementPredicate((e) => e == element);
      final title = (element.widget as SwitchListTile).title! as Text;
      rows[title.data!] = (
        tile: tester.getSize(row).width,
        reach: tester
                .getTopLeft(
                  find.descendant(of: row, matching: find.byType(Switch)),
                )
                .dx -
            tester.getTopLeft(find.text(title.data!)).dx,
      );
    }
    expect(rows, isNotEmpty);
    return rows;
  }

  for (final screen in ['settings', 'blocked accounts']) {
    for (final window in [tabletSize, wideSize, const Size(2560, 1440)]) {
      testWidgets(
          '$screen: labels and switches stay together at '
          '${window.width.toInt()} dp', (tester) async {
        final rows = await switchRows(tester, window, screen);
        for (final MapEntry(:key, :value) in rows.entries) {
          expect(value.reach, lessThanOrEqualTo(360), reason: key);
        }
      });
    }

    for (final width in [320.0, 360.0, 430.0]) {
      testWidgets('$screen: a ${width.toInt()} dp phone uses its full width',
          (tester) async {
        final rows = await switchRows(tester, Size(width, 800), screen);
        // An empty block list has no margins of its own.
        final margins = screen == 'settings' ? 32 : 0;
        for (final MapEntry(:key, :value) in rows.entries) {
          expect(value.tile, width - margins, reason: key);
        }
      });
    }
  }
}
