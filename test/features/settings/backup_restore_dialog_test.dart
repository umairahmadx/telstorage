/*
 * File: backup_restore_dialog_test.dart
 * Description: Widget tests for the restore confirmation dialog — summary
 * rendering, default keep-both policy, and the cancel/confirm outcomes.
 */

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telstorage/core/models/download_conflict_policy.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/widgets/backup_restore_dialog.dart';

void main() {
  Widget host({
    required void Function(RestoreDecision?) onResult,
    int fileCount = 3,
    double sizeMb = 6,
  }) {
    return MaterialApp(
      theme: ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: ElevatedButton(
            onPressed: () async {
              final result = await showBackupRestoreDialog(
                context,
                sourceName: 'Camera',
                fileCount: fileCount,
                totalSizeMb: sizeMb,
              );
              onResult(result);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
  }

  testWidgets('shows the count and restore destination', (tester) async {
    await tester.pumpWidget(host(onResult: (_) {}));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Restore "Camera"?'), findsOneWidget);
    expect(find.textContaining('3 file(s)'), findsOneWidget);
    expect(find.textContaining('TelStorage/Backup/Camera'), findsOneWidget);
    expect(find.text('Keep both'), findsOneWidget);
    expect(find.text('Overwrite'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
  });

  testWidgets('confirm returns the default keep-both policy', (tester) async {
    RestoreDecision? captured;
    await tester.pumpWidget(host(onResult: (r) => captured = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured!.policy, DownloadConflictPolicy.keepBoth);
  });

  testWidgets('choosing Skip returns the skip policy', (tester) async {
    RestoreDecision? captured;
    await tester.pumpWidget(host(onResult: (r) => captured = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await tester.pumpAndSettle();

    expect(captured!.policy, DownloadConflictPolicy.skip);
  });

  testWidgets('cancel returns null', (tester) async {
    RestoreDecision? captured;
    await tester.pumpWidget(host(onResult: (r) => captured = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(captured, isNull);
  });
}
