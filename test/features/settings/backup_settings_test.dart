/*
 * File: backup_settings_test.dart
 * Description: Widget tests for the uniform auto-backup source list and the
 * aggregate AUTO BACKUP settings card — Camera and every other source behave
 * identically, and status aggregates across sources.
 */

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/auto_backup_scheduler.dart';
import 'package:telstorage/core/theme/app_theme.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/backup_screen.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/backup/viewmodel/backup_sources_view_model.dart';
import 'package:telstorage/features/settings/presentation/screens/settings/widgets/settings_backup_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // google_fonts fetches Inter from fonts.gstatic.com at runtime; in widget
  // tests there is no HTTP mock, so each fetch stalls for minutes and the
  // first pump never settles. Disable fetching: styles fall back to the
  // bundled test font with zero network.
  GoogleFonts.config.allowRuntimeFetching = false;

  /// Grant-all probe used by widget tests (no timers, no platform channels).
  Future<bool> granted() async => true;

  late Directory tempDir;
  late Box<BackupRule> rulesBox;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_settings_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(BackupLedgerEntryAdapter());
    }
    rulesBox = await Hive.openBox<BackupRule>(AppConstants.backupRulesBox);
    await Hive.openBox<bool>(AppConstants.autoBackupStateBox);
    await Hive.openBox<BackupLedgerEntry>(AppConstants.backupLedgerBox);
    await rulesBox.clear();
    await Hive.box<BackupLedgerEntry>(AppConstants.backupLedgerBox).clear();
    await Hive.box<bool>(AppConstants.autoBackupStateBox).clear();
    await Hive.box<bool>(AppConstants.autoBackupStateBox)
        .put('backup_sources_seeded', true);
    await rulesBox.put(
      'camera',
      BackupRule(id: 'camera', albumName: 'Camera', enabled: false),
    );
  });

  tearDown(() async {
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  /// Grant-all probes shared by every test surface.
  BackupStatusProbes grantAllProbes() => BackupStatusProbes(
        permissionChecker: granted,
        connectionChecker: granted,
        unmeteredChecker: granted,
        chargingChecker: granted,
      );

  /// Builds the BackupScreen with deterministic probes.
  Widget backupScreen() {
    return MaterialApp(
      theme: ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      ),
      home: BackupScreen(
        viewModel: BackupSourcesViewModel(
          probes: grantAllProbes(),
          scheduler: AutoBackupScheduler.instance,
        ),
      ),
    );
  }

  /// Builds the Settings card with deterministic probes.
  Widget settingsCard() {
    return MaterialApp(
      theme: ThemeData.dark().copyWith(
        extensions: const [AppTheme.darkColorsExtension],
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SettingsBackupCard(
            enablePolling: false,
            viewModel: BackupSourcesViewModel(probes: grantAllProbes()),
          ),
        ),
      ),
    );
  }

  /// Seeds one non-camera folder source.
  Future<void> seedFolderRule({bool enabled = true}) async {
    await rulesBox.put(
      'dir:/storage/emulated/0/MyFolder',
      BackupRule(
        id: 'dir:/storage/emulated/0/MyFolder',
        albumName: 'MyFolder',
        enabled: enabled,
        createdAt: DateTime(2026, 2, 1),
        kind: 'directory',
        sourcePath: '/storage/emulated/0/MyFolder',
      ),
    );
  }

  group('aggregate settings card', () {
    testWidgets('renders title and master switch, persists toggle',
        (tester) async {
      await tester.pumpWidget(settingsCard());
      await tester.pump();

      expect(find.text('Auto Backup'), findsOneWidget);
      expect(rulesBox.get('camera')!.enabled, isFalse);

      await tester.runAsync(() async {
        await tester.tap(find.byType(Switch));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(rulesBox.get('camera')!.enabled, isTrue);
    });

    testWidgets('shows a source-neutral destination summary', (tester) async {
      await tester.pumpWidget(settingsCard());
      await tester.pump();

      expect(find.textContaining('root/Backup/<source>'), findsOneWidget);
    });

    testWidgets('status reflects a non-camera source when Camera is off',
        (tester) async {
      await tester.runAsync(() async {
        final camera = rulesBox.get('camera')!..enabled = false;
        await camera.save();
        await seedFolderRule();
      });
      await tester.pumpWidget(settingsCard());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();

      expect(find.text('Off'), findsNothing,
          reason: 'An enabled folder source must not read as Off');
      expect(find.textContaining('1 of 2 source(s) on'), findsOneWidget);
    });

    testWidgets('master switch enables every source', (tester) async {
      await tester.runAsync(() async {
        final camera = rulesBox.get('camera')!..enabled = false;
        await camera.save();
        await seedFolderRule(enabled: false);
      });
      await tester.pumpWidget(settingsCard());
      await tester.pump();

      await tester.runAsync(() async {
        await tester.tap(find.byType(Switch));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(rulesBox.get('camera')!.enabled, isTrue);
      expect(rulesBox.get('dir:/storage/emulated/0/MyFolder')!.enabled, isTrue,
          reason: 'The master switch governs every backup source');
    });
  });

  group('uniform source list', () {
    testWidgets('backup screen exposes one context-aware manual action',
        (tester) async {
      await tester.runAsync(() async {
        final rule = rulesBox.get('camera')!..enabled = true;
        await rule.save();
      });
      await tester.pumpWidget(backupScreen());
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Back up existing media'),
        250,
        scrollable: find.byType(Scrollable),
      );

      expect(find.byType(ElevatedButton), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Back up existing media'),
          findsOneWidget);
    });

    testWidgets('every source is a first-class row, including Camera',
        (tester) async {
      await tester.runAsync(seedFolderRule);
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      expect(find.text('Camera'), findsOneWidget,
          reason: 'The Camera source should be listed as a normal row');
      expect(find.text('MyFolder'), findsOneWidget,
          reason: 'A folder source should be listed as a normal row');
    });

    testWidgets('tapping any row reveals the same per-source settings',
        (tester) async {
      await tester.runAsync(seedFolderRule);
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      expect(find.text('Wi-Fi only'), findsNothing,
          reason: 'Per-source settings stay collapsed until a row is tapped');

      await tester.tap(find.text('MyFolder'));
      await tester.pump();

      expect(find.text('Wi-Fi only'), findsOneWidget,
          reason: 'Tapping a non-camera row must open its settings');
    });

    testWidgets('the destination copy follows the source name', (tester) async {
      await tester.runAsync(seedFolderRule);
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      await tester.tap(find.text('MyFolder'));
      await tester.pump();

      expect(find.textContaining('root/Backup/MyFolder'), findsOneWidget,
          reason: 'Destination copy must not hardcode Camera');
    });

    testWidgets('the expanded source shows its health summary', (tester) async {
      await tester.runAsync(() async {
        final camera = rulesBox.get('camera')!
          ..enabled = true
          ..albumFolderId = 'album-camera'
          ..lastRunAt = DateTime(2026, 1, 1, 3)
          ..lastResult = 'completed'
          ..lastUploadedCount = 7
          ..lastSkippedKnown = 2
          ..lastSkippedUnreadable = 1;
        await camera.save();
        // Two ledger rows backed up by this source so the count is real.
        final ledgerBox =
            await Hive.openBox<BackupLedgerEntry>(AppConstants.backupLedgerBox);
        await ledgerBox.put(
          'a1',
          BackupLedgerEntry(
            assetId: 'a1',
            fingerprint: 'fp-a1',
            destFileId: 'cloud-a1',
            destFolderId: 'album-camera',
          ),
        );
        await ledgerBox.put(
          'a2',
          BackupLedgerEntry(
            assetId: 'a2',
            fingerprint: 'fp-a2',
            destFileId: 'cloud-a2',
            destFolderId: 'album-camera',
          ),
        );
      });
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      await tester.tap(find.text('Camera'));
      await tester.pump();

      expect(find.textContaining('2 file(s) backed up'), findsOneWidget,
          reason: 'The health section must show the backing-up totals');
      expect(find.textContaining('3 skipped'), findsOneWidget,
          reason: 'The skip breakdown (duplicates + unreadable) must show');
    });

    testWidgets('a failed last run is surfaced as an issue', (tester) async {
      await tester.runAsync(() async {
        final camera = rulesBox.get('camera')!
          ..enabled = true
          ..lastRunAt = DateTime(2026, 1, 1, 3)
          ..lastResult = 'failed'
          ..lastFailedUploads = 2;
        await camera.save();
      });
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      await tester.tap(find.text('Camera'));
      await tester.pump();

      expect(find.textContaining('2 upload(s) failed'), findsOneWidget);
    });

    testWidgets('a removed Camera source is never resurrected', (tester) async {
      await tester.runAsync(() async {
        await rulesBox.clear();
      });
      await tester.pumpWidget(backupScreen());
      await tester.pump();

      expect(find.text('Camera'), findsNothing,
          reason: 'Deleting the default Camera source must be final');
      expect(find.text('No backup sources'), findsOneWidget);
    });
  });
}
