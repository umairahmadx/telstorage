/*
 * File: backup_settings_cards_window_test.dart
 * Description: Regression test ensuring the backup daily-window slider cannot persist a zero-length schedule window.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/backup_settings_cards.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('BackupSettingsCards prevents zero-length daily window',
      (tester) async {
    final rule = BackupRule(
      id: 'camera',
      albumName: 'Camera',
      enabled: true,
      windowStartMinutes: 120,
      windowEndMinutes: 300,
    );

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: BackupSettingsCards(
            rule: rule,
            onMutate: (change) async => change(rule),
          ),
        ),
      ),
    ));

    RangeSlider slider() =>
        tester.widget<RangeSlider>(find.byType(RangeSlider));

    // Drag end thumb back onto start: keep start and extend by one step.
    slider().onChanged!(const RangeValues(120, 120));
    expect(rule.windowStartMinutes, equals(120));
    expect(rule.windowEndMinutes, equals(150));
    expect(rule.isInWindow(DateTime(2026, 1, 1, 2, 5)), isTrue);

    // Midnight collapse must stay within the day bounds.
    slider().onChanged!(const RangeValues(0, 0));
    expect(rule.windowStartMinutes, equals(0));
    expect(rule.windowEndMinutes, equals(30));

    // Midnight-end collapse must stay within the day bounds.
    slider().onChanged!(const RangeValues(1440, 1440));
    expect(rule.windowStartMinutes, equals(1410));
    expect(rule.windowEndMinutes, equals(1440));

    // Start thumb dragged onto end: keep end and pull start back one step.
    slider().onChanged!(const RangeValues(300, 300));
    expect(rule.windowStartMinutes, equals(270));
    expect(rule.windowEndMinutes, equals(300));
  });
}
