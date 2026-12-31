/*
 * File: auto_backup_service_test.dart
 * Description: Unit tests for AutoBackupService scan-diff, eligibility,
 * backup path setup, watermark advance, retention, and free-space guard.
 */

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_ledger_entry.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/models/file_record.dart';
import 'package:telstorage/core/models/folder_record.dart';
import 'package:telstorage/core/services/auto_backup_engine.dart';
import 'package:telstorage/core/services/auto_backup_service.dart';
import 'package:telstorage/core/services/file_manager.dart';
import 'package:telstorage/core/services/hive_service.dart';
import 'package:telstorage/core/services/metadata_service.dart';
import 'package:telstorage/core/services/telegram_service.dart';
import 'package:telstorage/core/services/device_media_scanner.dart';

/// Fake AssetEntity exposing only the metadata the service reads.
class _FakeAsset extends AssetEntity {
  /// Constructs _FakeAsset.
  _FakeAsset({
    required super.id,
    super.title,
    super.modifiedDateSecond,
    super.typeInt = 1,
    int? fileSize,
    this.throwSize = false,
  })  : _fileSize = fileSize,
        super(width: 10, height: 10);

  /// Whether size reads throw (unresolvable asset path).
  final bool throwSize;
  final int? _fileSize;

  /// Asset kind reported to the service.
  @override
  AssetType get type => AssetType.image;

  @override
  Future<int> get fileSize async {
    if (throwSize) throw StateError('unreadable');
    return _fileSize ?? 1024;
  }
}

/// Recording FileManager double for folder/retention side effects.
class _RecordingFileManager extends FileManagerService {
  /// Constructs _RecordingFileManager.
  _RecordingFileManager(
    super.meta,
    super.telegram,
    super.hive,
  );

  /// Folder names created, in order.
  final List<String> createdFolders = [];

  /// Parent ids passed to createFolder, keyed by folder name.
  final Map<String, String?> createdParents = {};

  /// File ids deleted, in order.
  final List<String> deletedFiles = [];

  @override
  Future<void> createFolder(String name,
      {String? parentId, String? folderId}) async {
    createdFolders.add(name);
    createdParents[name] = parentId;
    await HiveService.instance.saveFolder(FolderRecord(
      id: folderId ?? 'id-$name-${createdFolders.length}',
      name: name,
      parentId: parentId,
      createdAt: DateTime(2025, 1, 1),
    ));
  }

  @override
  Future<void> deleteFile(String fileId) async {
    deletedFiles.add(fileId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<BackupLedgerEntry> ledgerBox;

  BackupRule cameraRule() => BackupRule(
        id: 'camera',
        albumName: 'Camera',
        enabled: true,
        backfillDone: true,
        createdAt: DateTime(2025, 6, 1),
        windowStartMinutes: 0,
        windowEndMinutes: 1440,
      );

  MediaAlbum cameraAlbum() => const MediaAlbum(
        id: 'album-camera',
        name: 'Camera',
        mediaCount: 2,
        pathEntity: null,
      );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_service_');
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
    await Hive.openBox<int>(AppConstants.partitionSyncBox);
    ledgerBox = await Hive.openBox<BackupLedgerEntry>(
      AppConstants.backupLedgerBox,
    );
    await ledgerBox.clear();
  });

  tearDown(() async {
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('isEligibleNow', () {
    test('disabled rule is not eligible', () async {
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final rule = cameraRule()..enabled = false;
      final result = await service.isEligibleNow(rule);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull!.reason, BackupBlockReason.disabled);
    });

    test('window, metered, and charging gates apply in order', () async {
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        isUnmetered: () async => false,
        isCharging: () async => false,
        requestPermission: () async => true,
      );
      final rule = cameraRule()
        ..windowStartMinutes = 120
        ..windowEndMinutes = 300;
      final outside = await service.isEligibleNow(
        rule,
        now: DateTime(2026, 1, 1, 12, 0),
      );
      expect(outside.dataOrNull!.reason, BackupBlockReason.outsideWindow);

      rule
        ..windowStartMinutes = 0
        ..windowEndMinutes = 1440;
      final metered = await service.isEligibleNow(
        rule,
        now: DateTime(2026, 1, 1, 3, 0),
      );
      expect(metered.dataOrNull!.reason, BackupBlockReason.metered);

      rule.wifiOnly = false;
      rule.chargingOnly = true;
      final charger = await service.isEligibleNow(
        rule,
        now: DateTime(2026, 1, 1, 3, 0),
      );
      expect(charger.dataOrNull!.reason, BackupBlockReason.notCharging);

      rule.chargingOnly = false;
      final ready = await service.isEligibleNow(
        rule,
        now: DateTime(2026, 1, 1, 3, 0),
      );
      expect(ready.dataOrNull!.isEligible, isTrue);
    });

    test('scheduled eligibility checks permission without requesting it',
        () async {
      var requestCount = 0;
      var statusChecks = 0;
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async {
          requestCount++;
          return true;
        },
        hasPermission: () async {
          statusChecks++;
          return true;
        },
        isUnmetered: () async => true,
      );

      final result = await service.isEligibleNow(cameraRule());

      expect(result.dataOrNull!.isEligible, isTrue);
      expect(statusChecks, 1);
      expect(requestCount, 0);
    });

    test('manual eligibility requests permission once', () async {
      var requestCount = 0;
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async {
          requestCount++;
          return true;
        },
        hasPermission: () async => true,
      );

      final result = await service.isEligibleNowManual(cameraRule());

      expect(result.dataOrNull!.isEligible, isTrue);
      expect(requestCount, 1);
    });
  });

  group('collectDueAssets', () {
    test('permission denial yields a failure, never a crash', () async {
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => false,
      );
      final result = await service.collectDueAssets(cameraRule());
      expect(result.isFailure, isTrue);
    });

    test('new assets are due; known fingerprints are skipped', () async {
      final known = _FakeAsset(
        id: 'a1',
        title: 'IMG_001.jpg',
        modifiedDateSecond: 1749000000,
        fileSize: 1024,
      );
      final fresh = _FakeAsset(
        id: 'a2',
        title: 'IMG_002.jpg',
        modifiedDateSecond: 1749100000,
        fileSize: 2048,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async =>
            page == 0 ? [known, fresh] : [],
      );
      const knownDto = BackupAsset(
        assetId: 'a1',
        title: 'IMG_001.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      await ledgerBox.put(
        'a1',
        BackupLedgerEntry(
          assetId: 'a1',
          fingerprint: knownDto.fingerprint,
          destFileId: 'cloud-a1',
          uploadedAt: DateTime(2025, 7, 1),
        ),
      );
      // The cloud copy must still exist in the local files index for the
      // fingerprint match to skip it (A6).
      await HiveService.instance.saveFile(FileRecord(
        fileId: 'cloud-a1',
        name: 'IMG_001.jpg',
        folderId: 'album-folder',
        metadataMessageId: 1,
        sizeMb: 0.001,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2025, 7, 1),
        chunkCount: 1,
        sha256Hash: 'h',
      ));
      final result = await service.collectDueAssets(cameraRule());
      expect(result.isSuccess, isTrue);
      final collected = result.dataOrNull!;
      expect(collected.uploads.map((u) => u.asset.assetId), ['a2']);
      expect(collected.plan.skippedKnown, 1);
    });

    test('ledger row from another album does not skip upload', () async {
      final asset = _FakeAsset(
        id: 'cross-a1',
        title: 'IMG_CROSS.jpg',
        modifiedDateSecond: 1749000000,
        fileSize: 1024,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async => page == 0 ? [asset] : [],
      );
      const dto = BackupAsset(
        assetId: 'cross-a1',
        title: 'IMG_CROSS.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      await ledgerBox.put(
        'cross-a1',
        BackupLedgerEntry(
          assetId: 'cross-a1',
          fingerprint: dto.fingerprint,
          destFileId: 'cloud-cross',
          destFolderId: 'other-album-folder',
          uploadedAt: DateTime(2025, 7, 1),
        ),
      );
      await HiveService.instance.saveFile(FileRecord(
        fileId: 'cloud-cross',
        name: 'IMG_CROSS.jpg',
        folderId: 'other-album-folder',
        metadataMessageId: 1,
        sizeMb: 0.001,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2025, 7, 1),
        chunkCount: 1,
        sha256Hash: 'h',
      ));
      final rule = BackupRule(
        id: 'camera',
        albumName: 'Camera',
        enabled: true,
        backfillDone: true,
        albumFolderId: 'camera-folder',
        createdAt: DateTime(2025, 6, 1),
        windowStartMinutes: 0,
        windowEndMinutes: 1440,
      );

      final result = await service.collectDueAssets(rule);

      expect(result.isSuccess, isTrue);
      final collected = result.dataOrNull!;
      expect(collected.plan.skippedKnown, 0);
      expect(collected.uploads.map((u) => u.asset.assetId), ['cross-a1']);
    });

    test('folder-scoped ledger row does not skip on unresolved album rule',
        () async {
      final asset = _FakeAsset(
        id: 'cross-first',
        title: 'IMG_FIRST.jpg',
        modifiedDateSecond: 1749000000,
        fileSize: 1024,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async => page == 0 ? [asset] : [],
      );
      const dto = BackupAsset(
        assetId: 'cross-first',
        title: 'IMG_FIRST.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      await ledgerBox.put(
        'cross-first',
        BackupLedgerEntry(
          assetId: 'cross-first',
          fingerprint: dto.fingerprint,
          destFileId: 'cloud-first',
          destFolderId: 'other-album-folder',
          uploadedAt: DateTime(2025, 7, 1),
        ),
      );
      await HiveService.instance.saveFile(FileRecord(
        fileId: 'cloud-first',
        name: 'IMG_FIRST.jpg',
        folderId: 'other-album-folder',
        metadataMessageId: 1,
        sizeMb: 0.001,
        mimeType: 'image/jpeg',
        uploadedAt: DateTime(2025, 7, 1),
        chunkCount: 1,
        sha256Hash: 'h',
      ));

      final result = await service.collectDueAssets(cameraRule());

      expect(result.isSuccess, isTrue);
      final collected = result.dataOrNull!;
      expect(collected.plan.skippedKnown, 0);
      expect(collected.uploads.map((u) => u.asset.assetId), ['cross-first']);
    });

    test('ledger hit whose cloud copy is gone is re-queued (A6)', () async {
      final gone = _FakeAsset(
        id: 'a1',
        title: 'IMG_001.jpg',
        modifiedDateSecond: 1749000000,
        fileSize: 1024,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async => page == 0 ? [gone] : [],
      );
      const knownDto = BackupAsset(
        assetId: 'a1',
        title: 'IMG_001.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      await ledgerBox.put(
        'a1',
        BackupLedgerEntry(
          assetId: 'a1',
          fingerprint: knownDto.fingerprint,
          destFileId: 'deleted-file',
          uploadedAt: DateTime(2025, 7, 1),
        ),
      );
      // No FileRecord for 'deleted-file': the user deleted the copy in-app.

      final result = await service.collectDueAssets(cameraRule());

      expect(result.isSuccess, isTrue);
      final collected = result.dataOrNull!;
      expect(collected.uploads.map((u) => u.asset.assetId), ['a1'],
          reason: 'A deleted backup copy must be uploaded again');
      expect(collected.plan.skippedKnown, 0);
      expect(collected.uploads.single.replacesFileId, isNull,
          reason: 'Stale destFileId must not be deleted again');
    });

    test('unreadable size counts as skippedUnresolvable', () async {
      final broken = _FakeAsset(
        id: 'bad',
        title: 'IMG_BAD.jpg',
        modifiedDateSecond: 1749000000,
        throwSize: true,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async => page == 0 ? [broken] : [],
      );
      final result = await service.collectDueAssets(cameraRule());
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull!.skippedUnresolvable, 1);
      expect(result.dataOrNull!.uploads, isEmpty);
    });

    test('duplicate scan rows are planned once (uploaded=count regression)',
        () async {
      final dup = _FakeAsset(
        id: 'dup-1',
        title: 'IMG_DUP.jpg',
        modifiedDateSecond: 1749000000,
        fileSize: 1024,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        requestPermission: () async => true,
        loadAlbums: () async => [cameraAlbum()],
        loadPage: (album, page, pageSize) async => page == 0 ? [dup, dup] : [],
      );
      final result = await service.collectDueAssets(cameraRule());
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull!.uploads.length, 1);
    });

    test('directory rule scans subfolders with tree-relative paths', () async {
      final root = Directory(p.join(tempDir.path, 'Docs'))..createSync();
      File(p.join(root.path, 'a.txt')).writeAsStringSync('a');
      Directory(p.join(root.path, 'sub')).createSync();
      File(p.join(root.path, 'sub', 'b.mp4')).writeAsStringSync('b');
      final rule = BackupRule(
        id: 'dir:${root.path}',
        albumName: 'Docs',
        enabled: true,
        backfillDone: true,
        createdAt: DateTime(2025, 6, 1),
        kind: 'directory',
        sourcePath: root.path,
      );
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final result = await service.collectDueAssets(rule);
      expect(result.isSuccess, isTrue);
      final uploads = result.dataOrNull!.uploads;
      expect(uploads.length, 2);
      final a = uploads.firstWhere((u) => u.asset.title == 'a.txt');
      final b = uploads.firstWhere((u) => u.asset.title == 'b.mp4');
      expect(a.asset.relativePath, '');
      expect(b.asset.relativePath, 'sub/');
      expect(b.asset.isVideo, isTrue);
      expect(a.asset.assetId, p.join(root.path, 'a.txt'));
    });

    test('directory ledger matches forward-slash rule path and backslash ids',
        () async {
      final root = Directory(p.join(tempDir.path, 'WinDocs'))..createSync();
      final file = File(p.join(root.path, 'a.txt'))..writeAsStringSync('abc');
      final stat = file.statSync();
      final rule = BackupRule(
        id: 'dir:${root.path.replaceAll('\\', '/')}',
        albumName: 'WinDocs',
        enabled: true,
        backfillDone: true,
        createdAt: DateTime(2025, 6, 1),
        kind: 'directory',
        sourcePath: root.path.replaceAll('\\', '/'),
      );
      final legacyAssetId = '${root.path.replaceAll('/', '\\')}\\a.txt';
      await ledgerBox.put(
        legacyAssetId,
        BackupLedgerEntry(
          assetId: legacyAssetId,
          fingerprint: BackupLedgerEntry.fingerprintFor(
            modifiedMs: stat.modified.millisecondsSinceEpoch,
            sizeBytes: stat.size,
          ),
          lastKnownPath: 'a.txt',
          destFileId: 'cloud-win-a',
        ),
      );
      await HiveService.instance.saveFile(FileRecord(
        fileId: 'cloud-win-a',
        name: 'a.txt',
        folderId: 'album-folder',
        metadataMessageId: 1,
        sizeMb: 0.001,
        mimeType: 'text/plain',
        uploadedAt: DateTime(2025, 7, 1),
        chunkCount: 1,
        sha256Hash: 'h',
      ));

      final result =
          await AutoBackupService(ledgerBox: ledgerBox).collectDueAssets(rule);

      expect(result.isSuccess, isTrue);
      final collected = result.dataOrNull!;
      expect(collected.uploads, isEmpty);
      expect(collected.plan.skippedKnown, 1);
    });

    test('directory rule without subfolders stays flat', () async {
      final root = Directory(p.join(tempDir.path, 'Flat'))..createSync();
      File(p.join(root.path, 'a.txt')).writeAsStringSync('a');
      Directory(p.join(root.path, 'sub')).createSync();
      File(p.join(root.path, 'sub', 'b.txt')).writeAsStringSync('b');
      final rule = BackupRule(
        id: 'dir:${root.path}',
        albumName: 'Flat',
        enabled: true,
        backfillDone: true,
        createdAt: DateTime(2025, 6, 1),
        kind: 'directory',
        sourcePath: root.path,
        includeSubfolders: false,
      );
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final result = await service.collectDueAssets(rule);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull!.uploads.map((u) => u.asset.title), ['a.txt']);
    });
  });

  group('ensureBackupPath', () {
    test('adopts existing Backup folder and creates album child', () async {
      final telegram = TelegramService();
      final meta = MetadataService(telegram);
      final files = _RecordingFileManager(
        meta,
        telegram,
        HiveService.instance,
      );
      await HiveService.instance.saveFolder(FolderRecord(
        id: 'backup-root',
        name: 'Backup',
        createdAt: DateTime(2025, 1, 1),
      ));
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        fileManager: files,
      );
      final rule = cameraRule();
      final result = await service.ensureBackupPath(
        'Camera',
        rule: rule,
      );
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull!.backupFolderId, 'backup-root');
      expect(files.createdFolders, ['Camera']);
      expect(files.createdParents['Camera'], 'backup-root');
      expect(rule.backupFolderId, 'backup-root');
      expect(rule.albumFolderId, isNotNull);
    });

    test('ensureSubfolderPath mirrors nested folders idempotently', () async {
      final telegram = TelegramService();
      final meta = MetadataService(telegram);
      final files = _RecordingFileManager(
        meta,
        telegram,
        HiveService.instance,
      );
      await HiveService.instance.saveFolder(FolderRecord(
        id: 'backup-root',
        name: 'Backup',
        createdAt: DateTime(2025, 1, 1),
      ));
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        fileManager: files,
      );
      final rule = cameraRule();
      await service.ensureBackupPath('Camera', rule: rule);

      final cache = <String, String>{};
      final first =
          await service.ensureSubfolderPath(rule, 'sub/deep/', cache: cache);
      final second =
          await service.ensureSubfolderPath(rule, 'sub/deep', cache: cache);
      expect(first.isSuccess, isTrue);
      expect(second.dataOrNull, first.dataOrNull);
      expect(files.createdFolders, ['Camera', 'sub', 'deep']);
      expect(files.createdParents['sub'], rule.albumFolderId);
      final subId =
          HiveService.instance.allFolders.firstWhere((f) => f.name == 'sub').id;
      expect(files.createdParents['deep'], subId);

      final rootLevel =
          await service.ensureSubfolderPath(rule, '', cache: cache);
      expect(rootLevel.dataOrNull, rule.albumFolderId);
    });
  });

  group('advanceWatermark + retention + free space', () {
    test('watermark records only completed uploads', () async {
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final rule = cameraRule();
      const asset = BackupAsset(
        assetId: 'done-1',
        title: 'IMG_DONE.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      const skipped = BackupAsset(
        assetId: 'todo-1',
        title: 'IMG_TODO.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      final uploads = [
        const BackupUploadItem(asset: asset, destinationName: 'IMG_DONE.jpg'),
        const BackupUploadItem(asset: skipped, destinationName: 'IMG_TODO.jpg'),
      ];
      final result = await service.advanceWatermark(
        rule: rule,
        uploads: uploads,
        destFileIdsByAssetId: {'done-1': 'cloud-done-1'},
        destFolderId: 'album-folder',
        deleteReplaced: false,
      );
      expect(result.isSuccess, isTrue);
      expect(ledgerBox.get('done-1')!.destFileId, 'cloud-done-1');
      expect(ledgerBox.get('todo-1'), isNull);
      expect(rule.lastUploadedCount, 1);
    });

    test('watermark persists the run skip counters', () async {
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final rule = cameraRule();
      const asset = BackupAsset(
        assetId: 'done-1',
        title: 'IMG_DONE.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );

      await service.advanceWatermark(
        rule: rule,
        uploads: [
          const BackupUploadItem(asset: asset, destinationName: 'IMG_DONE.jpg'),
        ],
        destFileIdsByAssetId: {'done-1': 'cloud-done-1'},
        deleteReplaced: false,
        skippedKnown: 4,
        skippedBackfill: 2,
        skippedCloudAdopted: 1,
        skippedOversized: 3,
        skippedType: 5,
        skippedUnreadable: 2,
        failedUploads: 0,
        planCapped: false,
      );

      expect(rule.lastSkippedKnown, 4);
      expect(rule.lastSkippedBackfill, 2);
      expect(rule.lastSkippedCloudAdopted, 1);
      expect(rule.lastSkippedOversized, 3);
      expect(rule.lastSkippedType, 5);
      expect(rule.lastSkippedUnreadable, 2);
      expect(rule.lastResult, 'completed');
    });

    test('watermark records failed and partial outcomes honestly', () async {
      const asset = BackupAsset(
        assetId: 'a1',
        title: 'IMG_A.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      final uploads = [
        const BackupUploadItem(asset: asset, destinationName: 'IMG_A.jpg'),
      ];

      final failedRule = cameraRule();
      await AutoBackupService(ledgerBox: ledgerBox).advanceWatermark(
        rule: failedRule,
        uploads: uploads,
        destFileIdsByAssetId: const {},
        deleteReplaced: false,
        failedUploads: 1,
      );
      expect(failedRule.lastResult, 'failed');

      final partialRule = cameraRule();
      await AutoBackupService(ledgerBox: ledgerBox).advanceWatermark(
        rule: partialRule,
        uploads: uploads,
        destFileIdsByAssetId: const {'a1': 'cloud-a1'},
        deleteReplaced: false,
        failedUploads: 1,
      );
      expect(partialRule.lastResult, 'partial');
      expect(partialRule.lastFailedUploads, 1);
    });

    test('watermark prunes replaced cloud copy ledger row', () async {
      await ledgerBox.put(
        'old-id',
        BackupLedgerEntry(
          assetId: 'old-id',
          fingerprint: 'old-fingerprint',
          lastKnownPath: '/Camera/IMG_A.jpg',
          destFileId: 'old-cloud',
          destFolderId: 'album-folder',
          uploadedAt: DateTime(2025, 6, 1),
        ),
      );
      final telegram = TelegramService();
      final files = _RecordingFileManager(
        MetadataService(telegram),
        telegram,
        HiveService.instance,
      );
      final service = AutoBackupService(
        ledgerBox: ledgerBox,
        fileManager: files,
      );
      final rule = cameraRule();
      const asset = BackupAsset(
        assetId: 'new-id',
        title: 'IMG_A.jpg',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );

      final result = await service.advanceWatermark(
        rule: rule,
        uploads: [
          const BackupUploadItem(
            asset: asset,
            destinationName: 'IMG_A.jpg',
            replacesFileId: 'old-cloud',
          ),
        ],
        destFileIdsByAssetId: const {'new-id': 'new-cloud'},
        destFolderId: 'album-folder',
      );

      expect(result.isSuccess, isTrue);
      expect(files.deletedFiles, equals(['old-cloud']));
      expect(ledgerBox.get('new-id')!.destFileId, 'new-cloud');
      expect(ledgerBox.get('old-id'), isNull);
    });

    test('watermark stores per-asset destination folders for trees', () async {
      final service = AutoBackupService(ledgerBox: ledgerBox);
      final rule = cameraRule();
      const asset = BackupAsset(
        assetId: 'tree-1',
        title: 'doc.pdf',
        relativePath: 'sub/',
        modifiedMs: 1749000000000,
        sizeBytes: 1024,
        isVideo: false,
      );
      final result = await service.advanceWatermark(
        rule: rule,
        uploads: [
          const BackupUploadItem(asset: asset, destinationName: 'doc.pdf'),
        ],
        destFileIdsByAssetId: {'tree-1': 'cloud-tree-1'},
        destFolderId: 'album-folder',
        destFolderIdsByAssetId: {'tree-1': 'sub-folder'},
        deleteReplaced: false,
      );
      expect(result.isSuccess, isTrue);
      expect(ledgerBox.get('tree-1')!.destFolderId, 'sub-folder');
      expect(rule.lastUploadedCount, 1);
    });
  });
}
