/*
 * File: auto_backup_scheduler_test.dart
 * Description: Unit tests for AutoBackupScheduler due-flag gating,
 * deterministic enqueue, completion watermarking, and logout teardown.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/errors/result.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/models/transfer_task.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_scheduler.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';
import 'package:telstorage/core/services/auto_backup_types.dart';
import 'package:telstorage/core/services/backup_run_lease.dart';
import 'package:telstorage/core/services/error_log_service.dart';
import 'package:telstorage/core/services/transfer_queue_service.dart';
import 'package:telstorage/features/upload/presentation/viewmodels/upload_view_model.dart';

/// Records AddUploads enqueues without driving the real upload queue.
class _RecordingUploadBloc extends UploadBloc {
  /// Every UploadTask passed to AddUploads, in order.
  final List<UploadTask> enqueued = [];

  /// Task ids passed to CancelUploadTask (C6).
  final List<String> cancelled = [];

  /// Status stamped on tasks as they are enqueued.
  TransferStatus enqueueStatus = TransferStatus.completed;

  @override
  void add(UploadEvent event) {
    if (event is AddUploads) {
      enqueued.addAll(event.tasks);
      for (final task in event.tasks) {
        TransferQueueService.instance.addTask(TransferTask(
          id: task.id,
          name: task.name,
          type: TransferType.upload,
          sizeMb: (task.size ?? 0) / 1048576,
          addedAt: DateTime.now(),
          status: enqueueStatus,
        ));
      }
      return;
    }
    if (event is CancelUploadTask) {
      cancelled.add(event.taskId);
      TransferQueueService.instance.cancelTask(event.taskId);
      return;
    }
    // Swallow every other event — never run real uploads in tests.
  }
}

/// Fake service returning canned eligibility/plan and recording side effects.
class _FakeBackupService extends AutoBackupService {
  /// Verdict returned by isEligibleNow.
  BackupEligibility eligibility;

  /// Verdict returned by isEligibleNowManual (for manual "Back up now").
  BackupEligibility? manualEligibility;

  /// Plan returned by collectDueAssets.
  BackupPlan plan;
  bool lastIncludeBackfill = false;
  bool failCollection = false;
  bool failWatermark = false;

  /// Rule ids whose collection should fail (multi-rule partial failures).
  final Set<String> failingRuleIds = {};

  /// Unresolvable-asset count reported by collectDueAssets.
  int skippedUnresolvable = 0;

  /// Optional per-rule plan builder (multi-rule runs).
  BackupPlan Function(BackupRule rule)? planBuilder;

  /// When set, isEligibleNow throws this exception instead of returning a
  /// verdict — simulates an unexpected failure during eligibility gating.
  Object? throwOnEligibility;

  /// destFileIdsByAssetId map of every advanceWatermark call, in order.
  final List<Map<String, String>> watermarkCalls = [];

  /// Skip/plan arguments passed to every advanceWatermark call, in order.
  final List<Map<String, Object?>> watermarkStats = [];

  /// Count of enforceRetention invocations.
  int retentionCalls = 0;

  /// Constructs _FakeBackupService.
  _FakeBackupService({
    required this.eligibility,
    required this.plan,
    required Box<BackupLedgerEntry> ledgerBox,
  }) : super(ledgerBox: ledgerBox);

  @override
  Future<Result<BackupEligibility>> isEligibleNow(
    BackupRule rule, {
    DateTime? now,
  }) async {
    if (throwOnEligibility != null) throw throwOnEligibility!;
    return Success(eligibility);
  }

  @override
  Future<Result<BackupEligibility>> isEligibleNowManual(
    BackupRule rule, {
    DateTime? now,
  }) async =>
      Success(manualEligibility ?? eligibility);

  @override
  Future<Result<BackupCollectResult>> collectDueAssets(
    BackupRule rule, {
    int maxItems = AutoBackupService.defaultMaxItems,
    int maxBytes = AutoBackupService.defaultMaxBytes,
    bool includeBackfill = false,
  }) async {
    lastIncludeBackfill = includeBackfill;
    if (failCollection || failingRuleIds.contains(rule.id)) {
      return const Failure(UnknownFailure('Backup scan failed'));
    }
    return Success(BackupCollectResult(
      plan: planBuilder?.call(rule) ?? plan,
      skippedUnresolvable: skippedUnresolvable,
    ));
  }

  @override
  Future<Result<String>> ensureSubfolderPath(
    BackupRule rule,
    String relativeDir, {
    Map<String, String>? cache,
  }) async =>
      Success(relativeDir.isEmpty ? 'album-1' : 'folder-$relativeDir');

  @override
  Future<Result<BackupPath>> ensureBackupPath(
    String albumName, {
    BackupRule? rule,
  }) async =>
      const Success(
        BackupPath(backupFolderId: 'backup-root', albumFolderId: 'album-1'),
      );

  @override
  Future<Result<void>> advanceWatermark({
    required BackupRule rule,
    required List<BackupUploadItem> uploads,
    required Map<String, String> destFileIdsByAssetId,
    String? destFolderId,
    Map<String, String>? destFolderIdsByAssetId,
    bool deleteReplaced = true,
    int skippedKnown = 0,
    int skippedBackfill = 0,
    int skippedCloudAdopted = 0,
    int skippedOversized = 0,
    int skippedType = 0,
    int skippedUnreadable = 0,
    int failedUploads = 0,
    bool planCapped = false,
    BackupPlan? plan,
  }) async {
    watermarkCalls.add(destFileIdsByAssetId);
    watermarkStats.add({
      'skippedKnown': plan?.skippedKnown ?? skippedKnown,
      'skippedBackfill': plan?.skippedBackfill ?? skippedBackfill,
      'skippedCloudAdopted': plan?.skippedCloudAdopted ?? skippedCloudAdopted,
      'skippedOversized': plan?.skippedOversized ?? skippedOversized,
      'skippedType': plan?.skippedType ?? skippedType,
      'skippedUnreadable': skippedUnreadable,
      'failedUploads': failedUploads,
      'planCapped': plan?.capped ?? planCapped,
    });
    if (failWatermark) {
      return const Failure(UnknownFailure('watermark failed'));
    }
    return const Success(null);
  }

  @override
  Future<Result<int>> enforceRetention(BackupRule rule) async {
    retentionCalls++;
    return const Success(0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<BackupRule> rulesBox;
  late Box<BackupLedgerEntry> ledgerBox;
  late Box<bool> stateBox;
  late _RecordingUploadBloc bloc;
  late _FakeBackupService fakeService;

  final registeredTasks = <String>[];
  final cancelledTasks = <String>[];
  final notifications = <String>[];

  BackupRule cameraRule({
    bool enabled = true,
    int windowStart = 0,
    int windowEnd = 1440,
  }) =>
      BackupRule(
        id: 'camera',
        albumName: 'Camera',
        enabled: enabled,
        backfillDone: true,
        createdAt: DateTime(2025, 6, 1),
        windowStartMinutes: windowStart,
        windowEndMinutes: windowEnd,
      );

  BackupAsset asset(String id, String title, {bool isVideo = false}) =>
      BackupAsset(
        assetId: id,
        title: title,
        modifiedMs: 1749000000000,
        sizeBytes: 2048,
        isVideo: isVideo,
      );

  String taskIdFor(BackupAsset a) => 'backup:${a.assetId}:${a.fingerprint}';

  AutoBackupScheduler buildScheduler({
    Future<({String path, bool isTemporary})?> Function(BackupAsset asset)?
        resolvePath,
    bool temporaryPaths = false,
    Duration pollInterval = const Duration(milliseconds: 10),
    Duration watchTimeout = const Duration(seconds: 2),
  }) =>
      AutoBackupScheduler(
        service: fakeService,
        rulesBox: rulesBox,
        stateBox: stateBox,
        uploadBloc: bloc,
        registerTask: (name) async => registeredTasks.add(name),
        cancelTask: (name) async => cancelledTasks.add(name),
        resolvePath: resolvePath ??
            ((a) async =>
                (path: '/fake/${a.title}', isTemporary: temporaryPaths)),
        notify: (title, body) async => notifications.add('$title|$body'),
        isUnmetered: () async => true,
        pollInterval: pollInterval,
        watchTimeout: watchTimeout,
      );

  setUp(() async {
    ErrorLogService.resetInstance();
    tempDir = await Directory.systemTemp.createTemp('backup_sched_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(FileRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(FolderRecordAdapter());
    }
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(BackupLedgerEntryAdapter());
    }
    await Hive.openBox<FileRecord>(AppConstants.filesBox);
    await Hive.openBox<FolderRecord>(AppConstants.foldersBox);
    rulesBox = await Hive.openBox<BackupRule>(AppConstants.backupRulesBox);
    ledgerBox = await Hive.openBox<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
    stateBox = await Hive.openBox<bool>(AppConstants.autoBackupStateBox);
    await rulesBox.clear();
    await ledgerBox.clear();
    await stateBox.clear();

    TransferQueueService.instance.clearAll();
    registeredTasks.clear();
    cancelledTasks.clear();
    notifications.clear();

    bloc = _RecordingUploadBloc();
    fakeService = _FakeBackupService(
      eligibility: const BackupEligibility(BackupBlockReason.ready),
      plan: const BackupPlan(uploads: [], adoptions: []),
      ledgerBox: ledgerBox,
    );
  });

  tearDown(() async {
    TransferQueueService.instance.clearAll();
    await bloc.close();
    ErrorLogService.resetInstance();
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('checkDueInBackground', () {
    test('sets the due flag only when the rule is eligible', () async {
      await rulesBox.put('camera', cameraRule());
      final scheduler = buildScheduler();

      final due = await scheduler.checkDueInBackground(
        now: DateTime(2026, 1, 1, 3, 0),
      );

      expect(due, isTrue);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);
    });

    test('disabled or outside-window rules never arm the flag', () async {
      final scheduler = buildScheduler();

      await rulesBox.put('camera', cameraRule(enabled: false));
      expect(
        await scheduler.checkDueInBackground(
          now: DateTime(2026, 1, 1, 3, 0),
        ),
        isFalse,
      );
      expect(stateBox.get(AppConstants.autoBackupDueKey), isNot(isTrue));

      await rulesBox.put(
        'camera',
        cameraRule(windowStart: 120, windowEnd: 300),
      );
      expect(
        await scheduler.checkDueInBackground(
          now: DateTime(2026, 1, 1, 12, 0),
        ),
        isFalse,
      );
      expect(stateBox.get(AppConstants.autoBackupDueKey), isNot(isTrue));
    });
  });

  group('consumeDueFlag', () {
    test('enqueues exactly 2 UploadTasks with deterministic ids', () async {
      final photo = asset('a1', 'IMG_001.jpg');
      final video = asset('a2', 'VID_001.mp4', isVideo: true);
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_001.jpg'),
          BackupUploadItem(asset: video, destinationName: 'VID_001.mp4'),
        ],
        adoptions: const [],
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);

      final scheduler = buildScheduler();
      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ran);
      expect(bloc.enqueued, hasLength(2));
      expect(
          bloc.enqueued.map((t) => t.id), [taskIdFor(photo), taskIdFor(video)]);
      expect(bloc.enqueued.every((t) => t.folderId == 'album-1'), isTrue);
      expect(fakeService.watermarkCalls, hasLength(1));
      expect(fakeService.watermarkCalls.single, {
        photo.assetId: taskIdFor(photo),
        video.assetId: taskIdFor(video),
      });
      expect(fakeService.retentionCalls, 1);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isFalse);
      expect(notifications, hasLength(1));
      expect(notifications.single, contains('1 photos, 1 videos'));
    });

    test('empty foreground run keeps retry armed when watermark fails',
        () async {
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      fakeService.failWatermark = true;
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ran);
      expect(outcome.needsRetry, isTrue);
      expect(fakeService.watermarkCalls, hasLength(1));
      expect(rulesBox.get('camera')!.lastResult, isNull);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);
    });

    test('watermark preserves plan skip stats and capped flag', () async {
      final photo = asset('s1', 'IMG_STATS.jpg');
      fakeService.skippedUnresolvable = 1;
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_STATS.jpg'),
        ],
        adoptions: const [],
        skippedKnown: 2,
        skippedBackfill: 1,
        skippedCloudAdopted: 1,
        skippedOversized: 1,
        skippedType: 1,
        capped: true,
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();

      await scheduler.consumeDueFlag();

      expect(fakeService.watermarkStats.single, {
        'skippedKnown': 2,
        'skippedBackfill': 1,
        'skippedCloudAdopted': 1,
        'skippedOversized': 1,
        'skippedType': 1,
        'skippedUnreadable': 1,
        'failedUploads': 0,
        'planCapped': true,
      });
    });

    test('no due flag and not manual → nothing enqueued', () async {
      await rulesBox.put('camera', cameraRule());
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.notDue);
      expect(bloc.enqueued, isEmpty);
      expect(fakeService.watermarkCalls, isEmpty);
    });

    test('manual run bypasses the due flag (Back up now)', () async {
      final photo = asset('m1', 'IMG_MANUAL.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_MANUAL.jpg'),
        ],
        adoptions: const [],
      );
      // Manual run uses isEligibleNowManual — set it to ready
      fakeService.manualEligibility =
          const BackupEligibility(BackupBlockReason.ready);
      await rulesBox.put('camera', cameraRule());
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(manual: true);

      expect(outcome.status, BackupRunStatus.ran);
      expect(bloc.enqueued, hasLength(1));
      expect(bloc.enqueued.single.id, taskIdFor(photo));
    });

    test('multi-rule partial failure reports failed and keeps retry armed',
        () async {
      final photoA = asset('a1', 'IMG_A.jpg');
      final photoB = asset('b1', 'IMG_B.jpg');
      fakeService.planBuilder = (rule) => BackupPlan(
            uploads: [
              BackupUploadItem(
                asset: rule.id == 'camera' ? photoA : photoB,
                destinationName:
                    rule.id == 'camera' ? 'IMG_A.jpg' : 'IMG_B.jpg',
              ),
            ],
            adoptions: const [],
          );
      fakeService.failingRuleIds.add('album:Screenshots');
      await rulesBox.put('camera', cameraRule());
      await rulesBox.put(
        'album:Screenshots',
        BackupRule(
          id: 'album:Screenshots',
          albumName: 'Screenshots',
          enabled: true,
          backfillDone: true,
          createdAt: DateTime(2025, 6, 1),
          windowStartMinutes: 0,
          windowEndMinutes: 1440,
        ),
      );
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.failed);
      expect(outcome.uploadedPhotos, 1);
      expect(outcome.label, contains('Backup scan failed'));
      expect(outcome.needsRetry, isTrue);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue,
          reason: 'The failed rule must be retried on the next pass');
    });

    test('manual run backs up every enabled rule in one pass', () async {
      final photoA = asset('a1', 'IMG_A.jpg');
      final photoB = asset('b1', 'IMG_B.jpg');
      fakeService.planBuilder = (rule) => BackupPlan(
            uploads: [
              BackupUploadItem(
                asset: rule.id == 'camera' ? photoA : photoB,
                destinationName:
                    rule.id == 'camera' ? 'IMG_A.jpg' : 'IMG_B.jpg',
              ),
            ],
            adoptions: const [],
          );
      await rulesBox.put('camera', cameraRule());
      await rulesBox.put(
        'album:Screenshots',
        BackupRule(
          id: 'album:Screenshots',
          albumName: 'Screenshots',
          enabled: true,
          backfillDone: true,
          createdAt: DateTime(2025, 6, 1),
          windowStartMinutes: 0,
          windowEndMinutes: 1440,
        ),
      );
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(manual: true);

      expect(outcome.status, BackupRunStatus.ran);
      expect(outcome.uploadedPhotos, 2);
      expect(
        bloc.enqueued.map((t) => t.id),
        containsAll([taskIdFor(photoA), taskIdFor(photoB)]),
      );
      expect(scheduler.runProgress.value, isNull);
    });

    test('directory rule uploads device paths into mirrored subfolders',
        () async {
      const doc = BackupAsset(
        assetId: '/sdcard/Docs/sub/a.pdf',
        title: 'a.pdf',
        relativePath: 'sub/',
        modifiedMs: 1749000000000,
        sizeBytes: 2048,
        isVideo: false,
      );
      fakeService.plan = const BackupPlan(
        uploads: [BackupUploadItem(asset: doc, destinationName: 'a.pdf')],
        adoptions: [],
      );
      await rulesBox.put(
        'dir:/sdcard/Docs',
        BackupRule(
          id: 'dir:/sdcard/Docs',
          albumName: 'Docs',
          enabled: true,
          backfillDone: true,
          createdAt: DateTime(2025, 6, 1),
          windowStartMinutes: 0,
          windowEndMinutes: 1440,
          kind: 'directory',
          sourcePath: '/sdcard/Docs',
        ),
      );
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(manual: true);

      expect(outcome.status, BackupRunStatus.ran);
      expect(outcome.uploadedPhotos, 1);
      expect(bloc.enqueued.single.path, '/sdcard/Docs/sub/a.pdf');
      expect(bloc.enqueued.single.folderId, 'folder-sub/');
      expect(bloc.enqueued.single.isTemporaryCacheFile, isFalse);
    });

    test('manual backfill stays pending when a bounded batch is capped',
        () async {
      fakeService.plan = const BackupPlan(
        uploads: [],
        adoptions: [],
        capped: true,
      );
      final rule = cameraRule()..backfillDone = false;
      await rulesBox.put('camera', rule);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(
        manual: true,
        backfill: true,
      );

      expect(fakeService.lastIncludeBackfill, isTrue);
      expect(outcome.backfillComplete, isFalse);
      expect(rulesBox.get('camera')!.backfillDone, isFalse);
    });

    test('manual backfill is marked complete only after a successful pass',
        () async {
      final rule = cameraRule()..backfillDone = false;
      await rulesBox.put('camera', rule);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(
        manual: true,
        backfill: true,
      );

      expect(outcome.backfillComplete, isTrue);
      expect(rulesBox.get('camera')!.backfillDone, isTrue);
    });

    test('a permanently unresolvable asset does not wedge retry or backfill',
        () async {
      // One corrupt asset that can never be read must not keep the run in
      // "needs retry" forever: that would re-arm the due flag every resume,
      // never mark the backfill done, and re-scan with no uploads each time.
      fakeService.skippedUnresolvable = 1;
      fakeService.plan = const BackupPlan(uploads: [], adoptions: []);
      final rule = cameraRule()..backfillDone = false;
      await rulesBox.put('camera', rule);
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(backfill: true);

      expect(outcome.needsRetry, isFalse,
          reason: 'Permanent skips are not transient failures');
      expect(rulesBox.get('camera')!.backfillDone, isTrue,
          reason: 'Backfill completes even when one file is unreadable');
      expect(stateBox.get(AppConstants.autoBackupDueKey), isFalse,
          reason: 'The due flag must clear so runs stop repeating');
    });

    test('a capped plan still requires a retry', () async {
      fakeService.plan = const BackupPlan(
        uploads: [],
        adoptions: [],
        capped: true,
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.needsRetry, isTrue,
          reason: 'Capping means more work remains in the next batch');
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);
    });

    test('backup outcomes are persisted in diagnostic logs', () async {
      final logBox = await Hive.openBox(AppConstants.errorLogsBox);
      ErrorLogService.withBox(logBox);
      await rulesBox.put('camera', cameraRule());
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag(manual: true);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(outcome.status, BackupRunStatus.ran);
      expect(
        logBox.values.whereType<Map>().any(
              (record) =>
                  record['tag'] == 'AutoBackup' &&
                  '${record['message']}'.contains('Backup run result=ran'),
            ),
        isTrue,
      );
    });

    test('ineligible verdict (F1 charging) enqueues nothing', () async {
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      fakeService.eligibility =
          const BackupEligibility(BackupBlockReason.notCharging);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ineligible);
      expect(outcome.label, 'Waiting for charger');
      expect(bloc.enqueued, isEmpty);
      // Flag stays armed on ineligible runs — retried when conditions change.
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);
    });

    test('failed scheduled attempt keeps the due flag for retry', () async {
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      fakeService.failCollection = true;
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.failed);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);
    });

    test('iOS temp paths create temporary UploadTasks (F3)', () async {
      final photo = asset('t1', 'IMG_IOS.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_IOS.jpg'),
        ],
        adoptions: const [],
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler(temporaryPaths: true);

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ran);
      expect(bloc.enqueued.single.isTemporaryCacheFile, isTrue);
    });

    test('active same-id task is deduped (A10)', () async {
      final photo = asset('d1', 'IMG_DUP.jpg');
      final other = asset('d2', 'IMG_OTHER.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_DUP.jpg'),
          BackupUploadItem(asset: other, destinationName: 'IMG_OTHER.jpg'),
        ],
        adoptions: const [],
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      TransferQueueService.instance.addTask(TransferTask(
        id: taskIdFor(photo),
        name: 'IMG_DUP.jpg',
        type: TransferType.upload,
        sizeMb: 0.01,
        addedAt: DateTime.now(),
        status: TransferStatus.uploading,
      ));
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ran);
      expect(bloc.enqueued.map((t) => t.id), [taskIdFor(other)]);
      expect(
        fakeService.watermarkCalls.single.keys.toList(),
        [other.assetId],
      );
    });

    test('failed upload is never watermarked (A9)', () async {
      final ok = asset('f1', 'IMG_OK.jpg');
      final bad = asset('f2', 'IMG_BAD.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: ok, destinationName: 'IMG_OK.jpg'),
          BackupUploadItem(asset: bad, destinationName: 'IMG_BAD.jpg'),
        ],
        adoptions: const [],
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();
      bloc.enqueueStatus = TransferStatus.waiting;

      final consuming = scheduler.consumeDueFlag();
      // Wait for both tasks to be enqueued before updating them — a fixed
      // delay is racy under full-suite load (tasks may not exist yet).
      final okId = taskIdFor(ok);
      final badId = taskIdFor(bad);
      while (TransferQueueService.instance.tasks
              .where((t) => t.id == okId || t.id == badId)
              .length <
          2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      TransferQueueService.instance
          .updateTask(okId, status: TransferStatus.completed);
      TransferQueueService.instance
          .updateTask(badId, status: TransferStatus.failed);
      final outcome = await consuming;

      expect(outcome.status, BackupRunStatus.ran);
      expect(outcome.uploadedPhotos, 1);
      expect(fakeService.watermarkCalls.single.keys.toList(), [ok.assetId]);
    });

    test('disabling mid-run cancels queued tasks (C6)', () async {
      final photo = asset('c1', 'IMG_CANCEL.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_CANCEL.jpg'),
        ],
        adoptions: const [],
      );
      final rule = cameraRule();
      await rulesBox.put('camera', rule);
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();
      bloc.enqueueStatus = TransferStatus.waiting;

      final consuming = scheduler.consumeDueFlag();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      rule.enabled = false;
      final outcome = await consuming;

      expect(bloc.cancelled, [taskIdFor(photo)]);
      expect(fakeService.watermarkCalls, isEmpty);
      expect(fakeService.retentionCalls, 0,
          reason: 'cancelled work must not prune existing backups');
      expect(stateBox.get(AppConstants.autoBackupDueKey), isFalse);
      expect(outcome.status, BackupRunStatus.ran);
    });

    test('all-failed upload run does not enforce retention', () async {
      final photo = asset('rf1', 'IMG_RETENTION_FAIL.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(
            asset: photo,
            destinationName: 'IMG_RETENTION_FAIL.jpg',
          ),
        ],
        adoptions: const [],
      );
      final rule = cameraRule()..retentionKeepLast = 5;
      await rulesBox.put('camera', rule);
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();
      bloc.enqueueStatus = TransferStatus.failed;

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.failed);
      expect(fakeService.watermarkCalls, hasLength(1));
      expect(fakeService.watermarkCalls.single, isEmpty);
      expect(
        fakeService.retentionCalls,
        0,
        reason: 'a failed run must not delete existing backups via retention',
      );
    });

    test(
        'unexpected exception in eligibility is caught and returns failed outcome',
        () async {
      fakeService.throwOnEligibility =
          StateError('unexpected eligibility boom');
      final rule = cameraRule();
      await rulesBox.put('camera', rule);
      await stateBox.put(AppConstants.autoBackupDueKey, true);
      final scheduler = buildScheduler();

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.failed);
      expect(outcome.label, 'Backup run failed');
    });

    test('a live background lease blocks the foreground run (F6)', () async {
      final leaseBox = await Hive.openBox<String>(
        AppConstants.backupRunLeaseBox,
      );
      await leaseBox.clear();
      await BackupRunLease(leaseBox).claim(backgroundRunOwner, DateTime.now());
      final photo = asset('lb1', 'IMG_LOCKED.jpg');
      fakeService.plan = BackupPlan(
        uploads: [
          BackupUploadItem(asset: photo, destinationName: 'IMG_LOCKED.jpg'),
        ],
        adoptions: const [],
      );
      await rulesBox.put('camera', cameraRule());
      await stateBox.put(AppConstants.autoBackupDueKey, true);

      final scheduler = AutoBackupScheduler(
        service: fakeService,
        rulesBox: rulesBox,
        stateBox: stateBox,
        leaseBox: leaseBox,
        uploadBloc: bloc,
        registerTask: (name) async => registeredTasks.add(name),
        cancelTask: (name) async => cancelledTasks.add(name),
        resolvePath: (a) async =>
            (path: '/fake/${a.title}', isTemporary: false),
        notify: (title, body) async => notifications.add('$title|$body'),
        isUnmetered: () async => true,
        pollInterval: const Duration(milliseconds: 10),
        watchTimeout: const Duration(seconds: 2),
      );

      final outcome = await scheduler.consumeDueFlag();

      expect(outcome.status, BackupRunStatus.ineligible);
      expect(outcome.label, contains('already running'));
      expect(bloc.enqueued, isEmpty,
          reason:
              'The foreground must not enqueue while the worker holds the lease');
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue,
          reason: 'A blocked run must leave the due flag for the lease holder');
    });
  });

  group('register and teardown', () {
    test('registerPeriodic registers the 15-minute task', () async {
      final scheduler = buildScheduler();
      await scheduler.registerPeriodic();
      expect(registeredTasks, [AutoBackupScheduler.periodicTaskName]);
    });

    test('teardown cancels periodic task and clears flag (A12)', () async {
      await rulesBox.put('camera', cameraRule());
      final scheduler = buildScheduler();
      await scheduler.checkDueInBackground(
        now: DateTime(2026, 1, 1, 3, 0),
      );
      expect(stateBox.get(AppConstants.autoBackupDueKey), isTrue);

      await scheduler.teardown();

      expect(cancelledTasks, [AutoBackupScheduler.periodicTaskName]);
      expect(stateBox.get(AppConstants.autoBackupDueKey), isFalse);
    });
  });
}
