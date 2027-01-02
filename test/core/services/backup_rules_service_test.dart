/*
 * File: backup_rules_service_test.dart
 * Description: Unit tests for the single-owner backup rule lifecycle service —
 * seeded default Camera, one-shot seeding marker, CRUD, and duplicate rejection.
 */

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:telstorage/core/constants/app_constants.dart';
import 'package:telstorage/core/models/backup_rule.dart';
import 'package:telstorage/core/services/backup_rules_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Box<BackupRule> rulesBox;
  late Box<bool> stateBox;
  late BackupRulesService service;

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tempDir = await Directory.systemTemp.createTemp('backup_rules_service_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(BackupRuleAdapter());
    }
    rulesBox = await Hive.openBox<BackupRule>(AppConstants.backupRulesBox);
    stateBox = await Hive.openBox<bool>(AppConstants.autoBackupStateBox);
    await rulesBox.clear();
    await stateBox.clear();
    service = BackupRulesService(rulesBox: rulesBox, stateBox: stateBox);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await Hive.close();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('seeded default Camera', () {
    test('seeds one Camera source the first time', () async {
      await service.seedDefaultSources();

      final camera = rulesBox.get(BackupRulesService.defaultCameraId);
      expect(camera, isNotNull);
      expect(camera!.albumName, 'Camera');
      expect(camera.kind, 'album');
      expect(camera.createdAt, isNotNull);
    });

    test('seeding is idempotent across calls', () async {
      await service.seedDefaultSources();
      await service.seedDefaultSources();

      expect(rulesBox.length, 1);
    });

    test(
      'does not seed Camera on desktop targets without a media library',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;

        await service.seedDefaultSources();

        expect(rulesBox.get(BackupRulesService.defaultCameraId), isNull);
        expect(
          service.hasSeededSources,
          isTrue,
          reason: 'The one-shot marker still prevents later reseeding',
        );
      },
    );

    test('a deleted Camera source is never resurrected', () async {
      await service.seedDefaultSources();
      await rulesBox.delete(BackupRulesService.defaultCameraId);

      await service.seedDefaultSources();

      expect(
        rulesBox.get(BackupRulesService.defaultCameraId),
        isNull,
        reason: 'The one-shot seeding marker must survive deletion',
      );
      expect(rulesBox.length, 0);
    });
  });

  group('add / remove / update', () {
    test('addAlbum creates a uniquely identified rule', () async {
      final result = await service.addAlbum('Screenshots');

      final rule = result.dataOrNull!;
      expect(rule.id, 'album:Screenshots');
      expect(rule.kind, 'album');
      expect(rule.enabled, isTrue);
      expect(rulesBox.get(rule.id), isNotNull);
    });

    test('addAlbum rejects a duplicate album name', () async {
      await service.addAlbum('Screenshots');

      final result = await service.addAlbum('screenshots');

      expect(
        result.isFailure,
        isTrue,
        reason: 'Album sources are matched case-insensitively',
      );
      expect(rulesBox.length, 1);
    });

    test('addDirectory normalizes separators and rejects duplicates', () async {
      final first = await service.addDirectory(r'C:\Users\me\Pictures');
      expect(first.dataOrNull!.sourcePath, 'C:/Users/me/Pictures');
      expect(first.dataOrNull!.kind, 'directory');

      final second = await service.addDirectory(r'C:\Users\me\Pictures');
      expect(second.isFailure, isTrue);
    });

    test('addDirectory rejects empty and whitespace paths', () async {
      for (final input in ['', '   ', '\t\n']) {
        final result = await service.addDirectory(input);
        expect(result.isFailure, isTrue,
            reason: 'Path "$input" should be rejected');
        expect(result.failureOrNull?.message, 'Folder path is empty');
      }
      expect(rulesBox.length, 0);
    });

    test('remove deletes only the targeted rule', () async {
      await service.seedDefaultSources();
      final added = await service.addAlbum('Screenshots');
      final id = added.dataOrNull!.id;

      final result = await service.remove(id);

      expect(result.isSuccess, isTrue);
      expect(rulesBox.get(id), isNull);
      expect(rulesBox.get(BackupRulesService.defaultCameraId), isNotNull);
    });

    test('update persists a mutation', () async {
      final added = await service.addAlbum('Screenshots');
      final id = added.dataOrNull!.id;

      await service.update(id, (rule) => rule.retentionKeepLast = 50);

      expect(rulesBox.get(id)!.retentionKeepLast, 50);
    });

    test('setAllEnabled flips every rule', () async {
      await service.seedDefaultSources();
      final added = await service.addAlbum('Screenshots');

      await service.setAllEnabled(true);

      expect(rulesBox.get(BackupRulesService.defaultCameraId)!.enabled, isTrue);
      expect(rulesBox.get(added.dataOrNull!.id)!.enabled, isTrue);

      await service.setAllEnabled(false);

      expect(
        rulesBox.get(BackupRulesService.defaultCameraId)!.enabled,
        isFalse,
      );
    });
  });

  group('listing', () {
    test('watches the live box and reports enabled sources', () async {
      await service.seedDefaultSources();
      final added = await service.addAlbum('Screenshots');
      expect(service.atLeastOneEnabled(), isTrue);

      await service.update(
        BackupRulesService.defaultCameraId,
        (rule) => rule.enabled = false,
      );
      await service.update(
        added.dataOrNull!.id,
        (rule) => rule.enabled = false,
      );

      expect(service.atLeastOneEnabled(), isFalse);
    });
  });
}
